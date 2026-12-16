"""A Windows collector transmits synthetic samples only to a temporary loopback server."""
import os
import secrets
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import patch
from urllib.parse import urlsplit

from server import DashboardServer, transaction
from test_dashboard import payload
from publisher import display_logs


class FishingLogTest(unittest.TestCase):
    def test_only_fishing_events_leave_the_machine(self):
        now = '2026-12-13T05:22:33.456Z'
        cases = [
            '第 8 竿检测到咬钩图标，自动收线。',
            '已完成第 9 轮烹饪',
            '钓鱼任务，账号：private-user',
            '成功上鱼，密码=secret',
            '好友消息：明天去钓鱼',
            '常驻辅助已启动：自动提竿、自动捕虫',
            r'海岸巡逻钓鱼报错 C:\Users\private-user\notes.txt',
        ]
        items = [{'timestamp':now, 'message':msg, 'type':'info'} for msg in cases]
        items.append({'timestamp':'private-user', 'message':'成功上鱼'})
        logs = display_logs({'private-user':items})
        self.assertEqual([v['text'] for v in logs],
                         [cases[0], '常驻辅助已启动（自动提竿）', '海岸巡逻钓鱼报错 [本机路径]'])
        self.assertNotIn("private-user", str(logs))

if os.name == "nt":
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "desktop-app"))
    import collector


@unittest.skipUnless(os.name == "nt", "Windows DPAPI and registry APIs")
class DesktopTest(unittest.TestCase):
    def test_only_fast_verified_connection_wins(self):
        from sync_worker import first_verified
        released=threading.Event()
        class Candidate:
            def __init__(self,slow=False):
                self.slow=slow
                self.closed=threading.Event()
            def connect(self):
                if self.slow:
                    released.wait(2)
            def close(self):
                self.closed.set()
        a,b=Candidate(True),Candidate()
        try:
            self.assertIs(first_verified([a,b],.02),b)
            self.assertFalse(b.closed.is_set())
        finally:
            released.set()
        self.assertTrue(a.closed.wait(1))

    def test_sync_worker_reconnects_and_negotiates_compression(self):
        from sync_worker import DashboardConnection
        import gzip, json
        from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
        received=[]
        class Endpoint(BaseHTTPRequestHandler):
            def log_message(self,*args): pass
            def do_POST(self):
                encoded=self.headers.get("Content-Encoding")=="gzip"
                body=self.rfile.read(int(self.headers["Content-Length"]))
                received.append((encoded,json.loads(gzip.decompress(body) if encoded else body)))
                code=503 if len(received)==1 else 415 if len(received)==3 else 200
                self.send_response(code)
                self.send_header("Content-Type","application/json")
                self.end_headers()
                self.wfile.write(b'{"reportVersion":"ok","acceptGzip":true}')
        with ThreadingHTTPServer(("127.0.0.1",0),Endpoint) as http:
            worker=threading.Thread(target=http.serve_forever,daemon=True)
            worker.start()
            try:
                conn=DashboardConnection("http://127.0.0.1:%s/fishing"%http.server_port,"fixture")
                sample={"online":True,"logs":[{"text":"test"*1600}]}
                self.assertEqual(conn.send(sample),"ok")
                self.assertEqual(conn.send(sample),"ok")
                self.assertEqual(conn.send(sample),"ok")
                conn.reconnect()
                self.assertEqual([row[0] for row in received],[False,False,True,False,True])
                self.assertTrue(all(row[1]==sample for row in received))
            finally:
                http.shutdown()

    def test_scheduled_wake_only_for_ledger(self):
        from sync_worker import LedgerWake
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            folder = root / "config/fishing_stats"
            folder.mkdir(parents=True)
            wake = LedgerWake(root)
            try:
                self.assertFalse(wake.wait(.05))
                (root / "other.txt").write_text("ignored")
                self.assertFalse(wake.wait(.05))
                started = time.monotonic()
                (folder / "sample.json").write_text("{}")
                self.assertTrue(wake.wait(1.5))
                self.assertLess(time.monotonic() - started, 1)
            finally:
                wake.close()

    def test_desktop_sync(self):
        with tempfile.TemporaryDirectory() as tmp:
            state = Path(tmp)
            with DashboardServer(0, state) as http:
                listener = threading.Thread(target=http.serve_forever, args=(.05,), daemon=True)
                listener.start()
                self.addCleanup(http.shutdown)
                site = f"http://127.0.0.1:{http.server_port}/fishing"
                with transaction(http.database, True) as db:
                    item = http.access.manage(db, "create", {"label": "test", "canSync": True})
                password = secrets.token_urlsafe(12)
                p = collector.verify(site, item["secret"], secondary=password, confirmation=password)
                self.assertNotIn(password, str(p))
                v = collector.Vault(state)
                v.save([p])
                self.assertNotIn(p["secret"].encode(), v.path.read_bytes())
                self.assertEqual(v.read(), [p])
                received = threading.Event()
                config = dict(maa_root=tmp, maa_port=12701, account_key=secrets.token_hex(10))
                fixture = payload(67)
                report = fixture.pop("report")
                owner = collector.Ledger(config["account_key"], "sample", 1, "2026", True)
                with patch.object(collector, "AccountSource") as stub, patch.object(
                        collector, "local_ledgers", return_value={owner.key: owner}):
                    stub.return_value.sample.return_value = fixture
                    stub.return_value.report = report
                    stub.return_value.report_failed = False
                    worker = collector.Capture(p, config, lambda msg, stopped=False: received.set())
                    worker.start()
                    try:
                        self.assertTrue(received.wait(5))
                    finally:
                        worker.stop()
                        worker.thread.join(5)
                    self.assertEqual(collector.request(p, "v1/snapshot")["logs"][0]["text"], "log-67")
                    self.assertEqual(collector.request(p, "v1/status")["deviceName"], "")
                    owner.key = "another-account"
                    received.clear()
                    second = collector.Capture(p, config, lambda msg, stopped=False: received.set())
                    second.start()
                    try:
                        self.assertTrue(received.wait(5))
                    finally:
                        second.stop()
                        second.thread.join(5)
                self.assertEqual(collector.request(p, "v1/status")["todayCatches"], 67)
                self.assertEqual(collector.request(p, "v1/snapshot")["logs"], [])
                self.assertFalse(collector.request(p, "v1/status")["running"])
                with patch.object(collector.webbrowser, "open", return_value=True) as browser:
                    collector.open_web(p)
                    target = browser.call_args.args[0]
                    self.assertNotIn(item["secret"], target)
                    self.assertTrue(urlsplit(target).fragment.startswith("ticket="))
                http.shutdown()

    def test_no_insecure_remote(self):
        for site in ("http://example.invalid/fishing", "https://user@host", "https://test.local/?key=test"):
            with self.assertRaises(ValueError):
                collector.site_url(site)
