"""Offline integration tests. All credentials, legacy ledgers and listeners are temporary."""
import hmac
import gzip
import hashlib
from unittest.mock import patch
import http.client
import json
import secrets
import sqlite3
import tempfile
import threading
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from datetime import date, timedelta
from publisher import summarize, fishing_event
from pathlib import Path
from urllib.parse import urlencode

from dashboard_keys import Problem, database, initialize, now_ms, sha
from server import DashboardServer, calendar_day, decode_upload, snapshot, store_upload

LEGACY = """
            CREATE TABLE IF NOT EXISTS report_days (
                day TEXT PRIMARY KEY, catches INTEGER NOT NULL, data TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS report (
                id INTEGER PRIMARY KEY CHECK (id = 1), version TEXT NOT NULL,
                updated_at TEXT, totals TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS live (
                id INTEGER PRIMARY KEY CHECK (id = 1), synced_at INTEGER NOT NULL,
                online INTEGER NOT NULL, running INTEGER, logs TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS report_details (
                id INTEGER PRIMARY KEY CHECK (id = 1), data TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS catch_samples (
                stamp INTEGER PRIMARY KEY, catches INTEGER NOT NULL
            );
        """


def payload(n, version="same-version"):
    stamp = "2026-12-11T10:00:00+08:00"
    session = {"id": str(n), "startedAt": stamp, "mode": "coastal", "status":"running", "catches": n, "duration_secs": 1800,
               "lastCatch": {"name": "金球鲀", "rarity": "gold", "cast": 410, "time": stamp, "radiant": True}}
    day = {"summary": {"catches": n, "casts": n + 2, "duration_secs": 1800, "sessions": 1},
           "fish": [{"name": "草鱼", "count": n}], "sessions": [session], "modes": {}}
    return {"online": True, "running": True, "deviceName": f"PC-{n}",
            "logs": [{"level": "success", "source": "test", "time": stamp, "text": f"log-{n}"}],
            "report": {"days": {calendar_day(): day}, "totals": {"catches": n}, "version": version,
                       "insights": {"prices": {"草鱼": {"name": "草鱼", "stars": [100]*3, "cook": True,
                                                      "quality": "normal"}}}}}


def two_tasks(catches=2, seconds=989, previous=280):
    """The last catch and the daily totals deliberately disagree across runs."""
    sample = payload(previous + catches)
    day = sample["report"]["days"][calendar_day()]
    day["summary"].update(sessions=2, duration_secs=10800 + seconds)
    current = day["sessions"][0]
    current.update(id="latest", catches=catches, duration_secs=seconds)
    current["lastCatch"].update(name="黄脚立", cast=catches, rarity="normal", radiant=False)
    day["sessions"].append({
        "id": "previous", "startedAt": "2026-12-11T05:00:00+08:00",
        "catches": previous, "duration_secs": 10800,
        "lastCatch": {"name": "草鱼", "cast": previous},
    })
    return sample


class DashboardTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.state = Path(tmp.name)
        self.viewer = secrets.token_hex(18)
        self.publisher = secrets.token_hex(24)
        self.cfg = {"viewer_sha256": sha(self.viewer), "publisher_sha256": sha(self.publisher),
                    "session_key": secrets.token_hex(32), "preserved": "yes"}
        (self.state / "server.json").write_text(json.dumps(self.cfg), encoding="utf-8")
        self.path = self.state / "dashboard.sqlite3"
        p = payload(17)
        self.legacy_values = {
            "report_days": [(calendar_day(), 17, json.dumps(p["report"]["days"][calendar_day()]))],
            "live": [(1, now_ms(), 1, 1, json.dumps(p["logs"]))],
            "report": [(1, "old", None, json.dumps({"catches": 17}))],
            "report_details": [(1, json.dumps(p["report"]["insights"]))],
            "catch_samples": [(now_ms() - 5000, 16), (now_ms(), 17)],
        }
        with closing(sqlite3.connect(self.path)) as db, db:
            db.executescript(LEGACY)
            for table, values in self.legacy_values.items():
                db.executemany(f"INSERT INTO {table} VALUES ({','.join('?' for _ in values[0])})", values)
        self.server = DashboardServer(0, self.state)
        self.port = self.server.server_port
        self.thread = threading.Thread(target=self.server.serve_forever, args=(.025,), daemon=True)
        self.thread.start()
        self.addCleanup(self.stop)
        self.admin = (self.state / "管理员口令.txt").read_text(encoding="utf-8").strip()
        self.secondary = secrets.token_urlsafe(16)
        self.ac = self.login(self.admin, True)

    def stop(self):
        self.server.shutdown()
        self.thread.join(2)
        self.server.server_close()

    def req(self, path, data=None, token=None, cookie=None, expect=200, extra=None, form=False):
        headers = dict(extra or {})
        if token:
            headers["Authorization"] = "Bearer " + token
        if cookie:
            headers["Cookie"] = cookie
        content = None
        if data is not None:
            headers["Content-Type"] = "application/x-www-form-urlencoded" if form else "application/json"
            content = (urlencode(data) if form else json.dumps(data)).encode()
        with closing(http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)) as client:
            client.request("GET" if data is None else "POST", "/fishing/" + path, content, headers)
            response = client.getresponse()
            raw = response.read()
            self.assertEqual(response.status, expect, (path, response.status, raw[:80] if expect == 200 else b""))
            self.assertIn("default-src 'self'", response.getheader("Content-Security-Policy"))
            return (json.loads(raw) if response.getheader("Content-Type").startswith("application/json") else raw,
                    response.headers)

    def proof(self,secret):
        step = self.req("api/auth/challenge",{},secret)[0]["step"]
        return {"secondary":self.secondary, **({"setup":True, "confirmation":self.secondary} if step=="setup" else {})}

    def authorize(self,secret):
        return self.req("api/auth/verify", self.proof(secret), secret)[0]

    def login(self, secret, admin=False, secure=False):
        data = {"password": secret}
        if not admin:
            data.update(self.proof(secret))
            if data.get("setup"): data["setup"]="true"
        _, h = self.req("admin/login" if admin else "login", data, form=True, expect=303,
                        extra={"X-Forwarded-Proto": "https"} if secure else None)
        cookie = h.get("Set-Cookie", "")
        self.assertIn("HttpOnly", cookie)
        self.assertEqual("Secure" in cookie, secure)
        self.assertEqual(cookie.startswith("vmp_admin_session="), admin)
        return cookie.split(";")[0]

    def create(self, **data):
        return self.req("api/admin/keys", {"label": "星夜", "canSync": True, **data}, cookie=self.ac)[0]

    def test_migration(self):
        initialize(self.path)
        with closing(database(self.path)) as db:
            for table, values in self.legacy_values.items():
                self.assertEqual([tuple(r)[1:] for r in db.execute(f"SELECT * FROM {table} WHERE key_id='default'")], values)
            self.assertEqual(db.execute("PRAGMA integrity_check").fetchone()[0], "ok")
        self.assertEqual(snapshot(self.path)["report"]["totals"]["catches"], 17)
        after = json.loads((self.state / "server.json").read_text(encoding="utf-8"))
        self.assertEqual(after.pop("admin_sha256"), sha(self.admin))
        self.assertEqual(self.cfg, after)
        with DashboardServer(0, self.state):
            self.assertEqual((self.state / "管理员口令.txt").read_text(encoding="utf-8").strip(), self.admin)

    def test_atomic_rollback(self):
        path = self.state / "broken.db"
        with closing(sqlite3.connect(path)) as db, db:
            db.executescript(LEGACY)
            db.execute("ALTER TABLE live ADD COLUMN something TEXT")
            db.execute("INSERT INTO report_days VALUES ('2001-01-01', 1, '{}')")
        with self.assertRaises(ValueError):
            initialize(path)
        with closing(sqlite3.connect(path)) as db:
            self.assertEqual(db.execute("SELECT * FROM report_days").fetchone(), ("2001-01-01", 1, "{}"))
            self.assertNotIn("key_id", [r[1] for r in db.execute("PRAGMA table_info(report_days)")])

    def test_legacy_roles_and_sessions(self):
        self.req("api/v1/status", token=self.publisher, expect=401)
        self.req("api/sync", payload(2), self.viewer, expect=401)
        writer=self.authorize(self.publisher)
        self.assertTrue(writer["canSync"])
        self.assertFalse(writer["canView"])
        self.req("api/v1/status",token=writer["clientToken"],expect=403)
        self.req("api/sync",payload(2),self.authorize(self.viewer)["clientToken"],expect=403)
        self.req("api/sync", payload(77), self.publisher)
        c = self.login(self.viewer)
        self.assertEqual(self.req("api/snapshot", cookie=c)[0]["report"]["totals"]["catches"], 77)
        self.req("api/admin/keys", cookie=c, expect=401)
        self.req("api/snapshot", cookie=self.ac, expect=401)
        self.login(self.admin, True, secure=True)
        self.req("api/admin/keys", cookie=self.ac, extra={"Origin":"https://example.invalid"})
        self.req("api/admin/keys", {}, cookie=self.ac, extra={"Origin":"https://example.invalid"}, expect=403)
        self.req("logout", {}, cookie=c, expect=303, form=True)
        self.req("api/snapshot", cookie=c, expect=401)
        self.req("admin/logout", {}, cookie=self.ac, expect=303, form=True)
        self.req("api/admin/keys", cookie=self.ac, expect=401)

    def test_fishing_lifecycle_is_separate_from_other_maa_tasks(self):
        token=self.authorize(self.create()["secret"])["clientToken"]
        packet=two_tasks(25,1044)
        sessions=packet["report"]["days"][calendar_day()]["sessions"]
        task=sessions[0]
        task.update(mode="inland_lake",status="running")
        def publish():
            packet["report"]["version"]=secrets.token_hex(8)
            self.req("api/sync",packet,token)
            return self.req("api/v1/status",token=token)[0]
        running=publish()
        self.assertTrue(running["running"])
        self.assertIsNone(running["taskEndedAt"])
        self.assertEqual(running["taskStatus"],"running")
        task.update(status="completed",endedAt="2026-12-11T10:17:24+08:00")
        idle=publish()
        self.assertTrue(idle["online"])
        self.assertFalse(idle["running"])
        self.assertEqual(idle["taskId"],running["taskId"])
        self.assertNotEqual(idle["statusTag"],running["statusTag"])
        self.assertEqual(idle["lastFinishedTask"]["status"],"completed")
        self.assertEqual(idle["lastFinishedTask"]["catches"],25)
        self.req("api/sync",{"online":True,"running":True},token)
        snap=self.req("api/v1/snapshot?withStatus=1",token=token)[0]
        self.assertFalse(snap["running"])
        self.assertFalse(snap["liveStatus"]["running"])
        sessions.insert(0,dict(task,id="new",startedAt="2026-12-11T11:00:00+08:00",mode="fixed",status="running"))
        live=publish()
        self.assertTrue(live["running"])
        self.assertEqual(live["lastFinishedTask"]["id"],idle["taskId"])
        sessions[0].update(status="stopped",stopReason="手动停止")
        ended=publish()
        self.assertFalse(ended["running"])
        self.assertEqual(ended["lastFinishedTask"]["reason"],"手动停止")
        sessions.insert(0,dict(task,id="passive",status="running",mode="assist"))
        passive=publish()
        self.assertFalse(passive["running"])
        self.assertEqual(passive["lastFinishedTask"]["id"],ended["taskId"])
        sessions.clear()
        self.assertFalse(publish()["running"])

    def test_status_uses_one_task_even_when_idle_or_offline(self):
        token = self.authorize(self.create()["secret"])["clientToken"]
        sample = two_tasks()
        for upload in (sample, {"online": True, "running": False}, {"online": False}):
            self.req("api/sync", upload, token)
            data = self.req("api/v1/status", token=token)[0]
            self.assertEqual((data["todayCatches"], data["totalCatches"]), (282, 282))
            self.assertEqual((data["taskCatches"], data["durationSecs"], data["taskCatchesPerHour"]),
                             (2, 989, 7.3))
            self.assertEqual((data["lastFish"], data["lastCastNo"]), ("黄脚立", 2))
            if not data["running"]:
                self.assertEqual(data["catchesPerHour"], round(282 * 3600 / 11789, 1))
        # An overnight task belongs to the day it started. Today's total resets independently.
        days = sample["report"]["days"]
        days["2001-01-01"] = days.pop(calendar_day())
        self.req("api/sync", sample, token)
        data = self.req("api/v1/status", token=token)[0]
        self.assertEqual((data["todayCatches"], data["taskCatches"], data["taskCatchesPerHour"]),
                         (0, 2, 7.3))

    def test_status_empty_task_and_zero_duration_never_inherit_previous_catches(self):
        token = self.authorize(self.create()["secret"])["clientToken"]
        empty = self.req("api/v1/status", token=token)[0]
        self.assertIsNone(empty["taskCatches"])
        self.assertIsNone(empty["taskCatchesPerHour"])
        for count, seconds, expected in [(0, 0, None), (0, 30, 0), (1, 0, None), (1, 30, 120)]:
            self.req("api/sync", two_tasks(count, seconds), token)
            data = self.req("api/v1/status", token=token)[0]
            self.assertEqual((data["taskCatches"], data["taskCatchesPerHour"]), (count, expected))
            self.assertEqual(data["todayCatches"], 280 + count)
            if count == 0:
                for key in ("lastFish", "lastFishTime", "lastFishRarity", "lastCastNo", "secondsSinceLastCatch"):
                    self.assertIsNone(data[key])
                self.assertFalse(data["lastFishRadiant"])
        legacy = payload(280)
        legacy["report"]["days"][calendar_day()]["sessions"] = []
        self.req("api/sync", legacy, token)
        data = self.req("api/v1/status", token=token)[0]
        self.assertEqual((data["todayCatches"], data["taskCatches"], data["taskCatchesPerHour"]),
                         (280, None, None))

    def wait_for_subscriber(self, key_id):
        end = time.monotonic() + 2
        while time.monotonic() < end:
            with self.server.changes.lock:
                if self.server.changes.listeners.get(key_id):
                    return
            time.sleep(.01)
        self.fail("status wait was not registered")

    def test_watch_commits_first_isolates_accounts_and_never_holds_sqlite(self):
        first, second = (self.authorize(self.create()["secret"]) for _ in range(2))
        a, b = first["clientToken"], second["clientToken"]
        self.req("api/sync", two_tasks(), a)
        data = self.req("api/v1/status", token=a)[0]
        self.assertEqual(data["syncState"], "online")
        route = "api/v1/status?wait=6&after=" + data["statusTag"]
        self.req(route, expect=401)
        self.req("api/v1/status?wait=9&after=bad", token=a, expect=400)
        with ThreadPoolExecutor(2) as pool:
            wait = pool.submit(self.req, route, token=a)
            self.wait_for_subscriber(first["keyId"])
            self.req("api/sync", two_tasks(50), b)
            self.assertFalse(wait.done(), "another account must not wake this watcher")
            self.req("api/sync", {"online":"no"}, a, expect=400)
            self.assertFalse(wait.done(), "invalid updates cannot wake listeners")
            started = time.monotonic()
            self.req("api/sync", two_tasks(5), a)
            changed = wait.result(timeout=2)[0]
            self.assertLess(time.monotonic() - started, 2)
            self.assertEqual((changed["keyId"], changed["taskCatches"]), (first["keyId"], 5))
            self.assertNotEqual(changed["statusTag"], data["statusTag"])
            # An upload between consecutive waits is returned immediately.
            self.assertEqual(pool.submit(self.req, route, token=a).result(timeout=2)[0]["taskCatches"], 5)
        self.assertFalse(self.server.changes.listeners)

    def test_watch_revalidates_and_only_revoked_profile_stops(self):
        account = self.create()
        first = self.authorize(account["secret"])
        second = self.authorize(account["secret"])
        a, b = first["clientToken"], second["clientToken"]
        data = self.req("api/v1/status",token=a)[0]
        self.assertEqual(data["syncState"], "waiting")
        path = "api/v1/status?wait=6&after=" + data["statusTag"]
        with ThreadPoolExecutor(2) as pool:
            wait = pool.submit(self.req, path, token=a, expect=401)
            self.wait_for_subscriber(first["keyId"])
            self.req("api/auth/logout", {}, a)
            self.req("api/sync", payload(5), b)
            self.assertEqual(wait.result(timeout=2)[0]["error"], "reauth_required")
            self.assertEqual(self.req("api/v1/status",token=b)[0]["taskCatches"], 5)
        self.assertFalse(self.server.changes.listeners)

    def test_watch_timeout_and_stale_heartbeat(self):
        token = self.authorize(self.create()["secret"])["clientToken"]
        self.req("api/sync", payload(3), token)
        before = self.req("api/v1/status",token=token)[0]
        start = time.monotonic()
        after = self.req("api/v1/status?wait=1&after="+before["statusTag"],token=token)[0]
        self.assertGreater(time.monotonic()-start, .8)
        self.assertEqual(before["statusTag"], after["statusTag"])
        self.assertGreater(after["serverTime"],before["serverTime"])
        self.assertFalse(self.server.changes.listeners)
        with patch("server.now_ms",return_value=before["syncedAt"]+36000):
            self.assertEqual(self.req("api/v1/status",token=token)[0]["syncState"],"stale")
        self.req("api/sync", {"online":False},token)
        self.assertEqual(self.req("api/v1/status",token=token)[0]["syncState"],"unavailable")

    def test_live_summary_on_authenticated_incremental_mobile_snapshots(self):
        account=self.authorize(self.create()["secret"])
        token=account["clientToken"]
        self.req("api/sync",two_tasks(21),token)
        before=self.req("api/v1/snapshot",token=token)[0]
        self.assertNotIn("liveStatus",before)
        path="api/v1/snapshot?"+urlencode({"withStatus":"1","key":before["key"],"logsTag":before["logsTag"]})
        self.req(path,expect=401)
        latest=self.req(path,token=token)[0]
        self.assertNotIn("report",latest)
        self.assertNotIn("logs",latest)
        self.assertEqual(latest["liveStatus"]["keyId"],account["keyId"])
        self.assertEqual(latest["liveStatus"]["taskCatches"],21)
        self.assertEqual(latest["liveStatus"]["syncedAt"], latest["syncedAt"])

    def test_pond_filter_preserves_real_totals_and_live_notification(self):
        today = calendar_day()
        yesterday = (date.fromisoformat(today) - timedelta(days=1)).isoformat()
        past = (date.fromisoformat(today) - timedelta(days=8)).isoformat()
        def session(day, n, at, mode="inland_lake"):
            return {"id": f"{day}-{mode}-{at:010d}", "mode": mode,
                    "started_at": f"{day}T{at:02d}:00:00+08:00",
                    "ended_at": f"{day}T{at:02d}:01:00+08:00",
                    "casts": n + 1, "catches": n, "duration_secs": 60,
                    "fish": {"草鱼": n}, "hourly": {str(at): {"active_secs": 60, "catches": n}},
                    "meta": {"route_end_mode": "turnaround", "patrol_profile": "line_contour_2d",
                             "target_quality": "gold_priority", "account": "NO_METADATA_LEAK"}}
        first, second, sea = session(today, 2, 8), session(today, 3, 9), session(today, 11, 10, "coastal")
        overnight = session(yesterday, 4, 23)
        overnight.update(ended_at=today+"T00:01:00+08:00", hourly={"0":{"active_secs":60,"catches":4}})
        raw = {"stats": {"days": {
            today: {"sessions": [first,second,sea,second]}, yesterday: {"sessions": [overnight]},
            past: {"sessions": [session(past, 7, 11)]}}}}
        report = summarize(raw, {"草鱼": {"stars": [10,20,30], "cook":True, "quality":"normal"}})
        self.assertEqual(report["totals"]["sessions"],5)
        self.assertNotIn(first["id"],json.dumps(report))
        self.assertNotIn("NO_METADATA_LEAK",json.dumps(report))
        self.assertTrue(fishing_event("鱼塘自动钓鱼已停止"))
        self.assertEqual(fishing_event("鱼塘的账号信息"),"")
        secret = self.create()["secret"]
        token = self.authorize(secret)["clientToken"]
        self.req("api/sync", {"online":True, "running":True, "report":report}, token=token)
        all_modes = self.req("api/v1/snapshot",token=token)[0]
        url = "api/v1/snapshot?mode=inland_lake"
        result = self.req(url+"&withStatus=1&key="+all_modes["key"],token=token)[0]
        self.assertNotEqual(result["key"],all_modes["key"])
        self.assertNotIn("recent",result)
        self.assertEqual(result["liveStatus"]["mode"],"coastal")
        self.assertEqual(result["liveStatus"]["taskCatches"],11)
        self.assertEqual(result["liveStatus"]["todayPondCatches"],5)
        self.assertEqual(result["liveStatus"]["todayCatches"],16)
        view = result["report"]
        self.assertFalse(view["latestIsCurrent"])
        self.assertEqual(view["latestSession"]["target_quality"],"gold_priority")
        self.assertEqual(view["filterMode"],"inland_lake")
        self.assertEqual(view["totals"]["catches"],16)
        self.assertEqual(view["daily"]["summary"]["catches"],5)
        self.assertEqual(view["daily"]["fish"][0]["count"],5)
        self.assertEqual(view["catchesPerHour"],150)
        self.assertEqual(view["insights"]["dates"][today]["revenue"],[50,100,150])
        self.assertEqual(view["insights"]["calendar"][today]["hours"]["0"],[4,60])
        self.assertNotIn("10",view["insights"]["calendar"][today]["hours"])
        self.assertNotIn("report",self.req(url+"&key="+result["key"],token=token)[0])
        cookie=self.login(secret)
        for period, total in [("all",16),("week",9),(yesterday,4)]:
            data = self.req("api/snapshot?mode=inland_lake&date="+period,cookie=cookie)[0]
            self.assertEqual(data["report"]["daily"]["summary"]["catches"],total)
        self.req("api/v1/snapshot?mode=other",token=token,expect=400)
        other = self.authorize(self.create()["secret"])["clientToken"]
        empty = self.req(url,token=other)[0]["report"]
        self.assertIsNone(empty["daily"])
        self.assertEqual(empty["totals"]["catches"],0)
        self.assertIsNone(empty["latestSession"])
        self.assertEqual(empty["days"],[])

    def test_pond_filter_before_200_session_limit_and_summary_only_ledger(self):
        day = calendar_day()
        old = (date.fromisoformat(day)-timedelta(days=3)).isoformat()
        report = summarize({"stats":{"days":{
            day:{"sessions":[{"id":f"{day}-inland_lake-{i:010d}", "mode":"inland_lake",
                              "catches":1,"casts":1,"duration_secs":60,"fish":{"草鱼":1}} for i in range(210)]},
            old:{"summary":{"catches":40,"by_mode":{"inland_lake":{"catches":2,"sessions":1}}},
                 "fish":{"金球鲀":40}}
        }}})
        store_upload(self.path,{"online":False,"report":report})
        view=snapshot(self.path,"all",mode="inland_lake")["report"]
        self.assertEqual(len(view["daily"]["sessions"]),200)
        self.assertEqual(view["daily"]["summary"]["catches"],212)
        self.assertEqual(view["daily"]["summary"]["sessions"],211)
        self.assertEqual(view["daily"]["fish"],[{"name":"草鱼","count":210,"rarity":None,"radiant":0}])
        self.assertEqual(snapshot(self.path,old,mode="inland_lake")["report"]["daily"]["fish"],[])

    def test_wait_capacity_falls_back_to_regular_authenticated_status(self):
        account=self.authorize(self.create()["secret"])
        token=account["clientToken"]
        before=self.req("api/v1/status",token=token)[0]
        path="api/v1/status?wait=6&after="+before["statusTag"]
        with patch.object(self.server.changes,"capacity",threading.BoundedSemaphore(0)):
            start=time.monotonic()
            after=self.req(path,token=token)[0]
            self.assertLess(time.monotonic()-start,1.5)
            self.assertEqual(after["keyId"],account["keyId"])
            self.req(path,expect=401)
        self.assertFalse(self.server.changes.listeners)

    def test_formats(self):
        for size in (6, 8, 12, 16, 32):
            self.assertRegex(self.create(kind="digits", length=size)["secret"], r"^\d{%d}$" % size)
        for size in (5, 33):
            self.req("api/admin/generate", {"kind": "digits", "length": size}, cookie=self.ac, expect=400)
        for size in (20, 24):
            self.assertRegex(self.create(kind="strong", length=size)["secret"], r"^[a-zA-Z0-9]{%d}$" % size)
        custom = secrets.token_hex(9)
        created = self.create(secret="  " + custom + "  ")
        self.assertEqual(created["secret"], custom)
        for item in (custom, self.viewer, self.publisher):
            self.req("api/admin/keys", {"label":"duplicate","secret":item}, cookie=self.ac, expect=409)
        for item in ("12345", "aa@123", "A"*65):
            self.req("api/admin/keys", {"label":"invalid","secret":item}, cookie=self.ac, expect=400)
        listing = self.req("api/admin/keys", cookie=self.ac)[0]
        self.assertNotIn(custom, json.dumps(listing))
        self.assertNotIn("key_hash", json.dumps(listing))
        self.assertNotIn(custom.encode(), self.path.read_bytes())

    def test_isolation(self):
        creds = [self.create(label="空间"+str(n)) for n in (12, 24)]
        first,second = (x["secret"] for x in creds)
        a,b = (self.authorize(key)["clientToken"] for key in (first,second))
        aid,bid = (x["key"]["keyId"] for x in creds)
        with ThreadPoolExecutor(4) as pool:
            list(pool.map(lambda x: self.req("api/sync", payload(x[1]), x[0]), [(a,12),(b,24)]*4))
        self.req("api/sync", {"online":True,"running":True}, a)
        sa = self.req("api/v1/snapshot", token=a)[0]
        for suffix in ("?date=all", "?date=week", "?key="+sa["key"]):
            sb = self.req("api/v1/snapshot" + suffix, token=b)[0]
            self.assertEqual(sb["report"]["daily"]["summary"]["catches"], 24)
            self.assertEqual(sb["logs"][0]["text"], "log-24")
        self.assertEqual(sa["logs"][0]["text"],"log-12")
        self.assertNotIn("report", self.req("api/v1/snapshot?key="+sa["key"],token=a)[0])
        info = self.req("api/v1/status", token=b)[0]
        self.assertEqual([info[k] for k in ("deviceName","todayCatches","totalCatches","catchesPerHour","lastCastNo",
                                            "estimatedIncomeDirect","estimatedIncomeSoup")],["PC-24",24,24,48,410,2400,2880])
        self.assertTrue(info["online"] and info["lastFishRadiant"])
        c = self.login(first)
        self.req("api/viewer/switch", {"keyId":bid},cookie=c,expect=403)
        self.req("api/viewer/bind", {"secret":second,**self.proof(second)},cookie=c)
        self.assertEqual(self.req("api/snapshot",cookie=c)[0]["keyId"],bid)
        self.req("api/viewer/switch", {"keyId":aid},cookie=c)
        self.assertEqual(self.req("api/snapshot",cookie=c)[0]["keyId"],aid)
        self.req("api/viewer/remove", {"keyId":aid},cookie=c)
        self.assertEqual(self.req("api/snapshot",cookie=c)[0]["keyId"],bid)
        self.req("api/viewer/remove", {"keyId":bid},cookie=c)
        self.req("api/snapshot",cookie=c,expect=401)
        self.req("api/sync", {"online":False}, token=b)
        with closing(database(self.path)) as db:
            self.assertTrue(db.execute("SELECT 1 FROM catch_samples WHERE key_id=?",(aid,)).fetchone())
            self.assertFalse(db.execute("SELECT 1 FROM catch_samples WHERE key_id=?",(bid,)).fetchone())

    def test_rotation_expiry_and_delete(self):
        a = self.create()
        token, key = self.authorize(a["secret"])["clientToken"], a["key"]["keyId"]
        self.req("api/sync",payload(41),token)
        ticket = self.req("api/auth/web-ticket",{},token)[0]["ticket"]
        _, headers = self.req("api/viewer/redeem", {"ticket":ticket})
        c = headers["Set-Cookie"].split(";")[0]
        self.req("api/viewer/redeem", {"ticket":ticket},expect=401)
        self.req("api/snapshot",cookie=c)
        uri = "api/admin/keys/"+key+"/"
        new = self.req(uri+"rotate",{"kind":"digits","length":16},cookie=self.ac)[0]["secret"]
        self.req("api/v1/status",token=token,expect=401)
        self.req("api/snapshot",cookie=c,expect=401)
        renewed=self.authorize(new)["clientToken"]
        self.assertEqual(self.req("api/v1/status",token=renewed)[0]["totalCatches"],41)
        for update in ({"enabled":False},{"enabled":True,"expiresAt":now_ms()-5}):
            self.req(uri+"update",update,cookie=self.ac)
            self.req("api/sync",payload(2),renewed,expect=401)
            self.assertFalse(self.req("api/auth/verify",{},new,expect=403)[0]["valid"])
        self.req(uri+"update",{"expiresAt":None,"canSync":False,"notes":"只读"},cookie=self.ac)
        new_session=self.authorize(new)["clientToken"]
        self.req("api/v1/status",token=new_session)
        self.req("api/sync",payload(2),new_session,expect=403)
        self.req(uri+"delete",{},cookie=self.ac,expect=400)
        self.req(uri+"delete",{"confirm":key},cookie=self.ac)
        self.req("api/admin/keys/default/delete",{"confirm":"default"},cookie=self.ac,expect=403)
        with closing(database(self.path)) as db:
            self.assertFalse(db.execute("SELECT 1 FROM report WHERE key_id=?",(key,)).fetchone())
            self.assertFalse(db.execute("PRAGMA foreign_key_check").fetchall())
        self.assertEqual(snapshot(self.path)["report"]["totals"]["catches"],17)

    def test_existing_viewer_cookie(self):
        value = f"{int(time.time()) + 600}.{secrets.token_hex(16)}"
        sign = hmac.new(bytes.fromhex(self.cfg["session_key"]), value.encode(), hashlib.sha256).hexdigest()
        c = f"vmp_session={value}.{sign}"
        self.req("api/snapshot", cookie=c,expect=401)
        self.req("logout", {}, cookie=c, form=True, expect=303)
        self.req("api/snapshot", cookie=c, expect=401)

    def test_compressed_sync_and_bounds(self):
        token = self.authorize(self.create()["secret"])["clientToken"]
        reply = self.req("api/sync", payload(1), token)[0]
        self.assertTrue(reply["acceptGzip"])
        raw = json.dumps(two_tasks(17)).encode()
        compressed = gzip.compress(raw)
        def post(body, encoding, expected):
            with closing(http.client.HTTPConnection("127.0.0.1", self.port,timeout=5)) as client:
                client.request("POST","/fishing/api/sync",body,{
                    "Authorization":"Bearer " + token,
                    "Content-Type":"application/json","Content-Encoding":encoding})
                response=client.getresponse()
                self.assertEqual(response.status,expected)
                return json.loads(response.read())
        self.assertEqual(post(compressed,"gzip",200)["keyId"],reply["keyId"])
        post(compressed[:-1],"gzip",400)
        post(compressed+b"extra","gzip",400)
        post(gzip.compress(raw)+compressed,"gzip",400)
        post(b"malformed","gzip",400)
        post(raw,"br",415)
        with self.assertRaises(Problem) as large:
            decode_upload(gzip.compress(b"x"*2049),"gzip",2048)
        self.assertEqual(large.exception.status,413)
        self.assertEqual(self.req("api/v1/status",token=token)[0]["taskCatches"],17)
        post(json.dumps(payload(8)).encode(),"identity",200)
        self.assertEqual(self.req("api/v1/status",token=token)[0]["taskCatches"],8)

    def test_release_hint_for_authenticated_older_apps_only(self):
        self.server.joint_release = "2.2.1"
        self.server.client_versions = {"windows":"2.2.1", "android":"2.2.1"}
        custom = "试用中 · {剩余}"
        key = self.create(timeText=custom, expiresAt=now_ms()+3600000)
        proof = self.authorize(key["secret"])
        token = proof["clientToken"]
        self.assertEqual(proof["timeText"], custom)
        baseline = self.req("api/v1/status", token=token)[0]
        for app in ("V1ewMaaPetit/2.2.0","V1ewMaaPetit/2.1.5","V1ewMaaPetit/2.1.0"):
            meta = {"User-Agent":app}
            current = self.req("api/v1/status", token=token, extra=meta)[0]
            self.assertEqual(current["expiresAt"],baseline["expiresAt"])
            self.assertIn(custom,current["timeText"])
            self.assertIn("可更新 2.2.1",current["timeText"])
            self.assertEqual(current["timeText"].count("{剩余}"),1)
            snap = self.req("api/v1/snapshot?withStatus=1", token=token, extra=meta)[0]
            self.assertEqual(current["timeText"],snap["access"]["timeText"])
            self.assertEqual(current["timeText"],snap["liveStatus"]["timeText"])
            self.assertEqual(current["statusTag"],snap["liveStatus"]["statusTag"])
            self.assertNotEqual(current["statusTag"],baseline["statusTag"])
        for app in ("V1ewMaaPetit/2.2.1","V1ewMaaPetit/2.10.1","V1ewMaaPetit/2.1.5 user","browser/2.1.0"):
            reply=self.req("api/v1/status", token=token,extra={"User-Agent":app})[0]
            self.assertEqual(reply["timeText"],custom)
        self.assertEqual(self.authorize(key["secret"])["timeText"],custom)
        self.server.joint_release=None
        reply=self.req("api/v1/status",token=token,extra={"User-Agent":"V1ewMaaPetit/2.1.5"})[0]
        self.assertEqual(reply["timeText"],custom)

    def test_227_requires_windows_upgrade_without_disrupting_android_or_web(self):
        old={"User-Agent":"V1ewMaaPetit/2.2.6"}
        new={"User-Agent":"V1ewMaaPetit/2.2.7"}
        raw=self.create()["secret"]
        win=self.authorize(raw)["clientToken"]
        phone=self.req("api/auth/verify",{**self.proof(raw),"viewer":True},raw,extra=old)[0]["clientToken"]
        self.req("api/auth/challenge",{"viewer":True},raw,extra=old)
        for version in ("2.2.0","2.2.4","2.2.5","2.2.6"):
            ua={"User-Agent":"V1ewMaaPetit/"+version}
            for path in ("api/auth/challenge","api/auth/verify"):
                fail=self.req(path,{"viewer":False},raw,extra=ua,expect=426)[0]
                self.assertEqual(fail["minimumVersion"],"2.2.7")
                self.assertTrue(fail["mandatory"])
            self.req("api/sync",payload(99),win,extra=ua,expect=426)
            self.req("api/v1/snapshot",token=win,extra=ua,expect=426)
            self.req("api/v1/status",token=win,extra=ua,expect=401)
            self.req("api/downloads",extra=ua)
        self.req("api/v1/status",token=phone,extra=old)
        live=self.req("api/v1/snapshot?withStatus=1",token=phone,extra=old)[0]
        self.assertNotIn("可更新 2.2.7",live["access"]["timeText"])
        self.req("api/snapshot",cookie=self.login(raw))
        self.req("api/v1/snapshot",token=win,extra=new)
        self.req("api/v1/status",token=win,extra=new)
        self.req("api/sync",payload(17),win,extra=new)
        self.assertEqual(self.req("api/v1/status",token=phone,extra=old)[0]["totalCatches"],17)

    def test_desktop_access_isolates_accounts_and_checks_expiry(self):
        agent={"User-Agent":"V1ewMaaPetit/2.2.7"}
        url="api/v1/desktop-access"
        self.req(url,extra=agent,expect=401)
        self.req(url,cookie=self.ac,extra=agent,expect=401)
        self.req(url,token=self.publisher,extra=agent,expect=401)
        new=self.req("api/admin/keys",{"label":"常用"},cookie=self.ac)[0]
        secret=new["secret"]
        self.req(url,token=secret,extra=agent,expect=401)
        proof=self.req("api/auth/verify",{**self.proof(secret),"viewer":False},secret,extra=agent)[0]
        token=proof["clientToken"]
        self.req(url,token=token,expect=426)
        info,h=self.req(url,token=token,extra=agent)
        self.assertEqual(h["Cache-Control"],"no-store")
        self.assertTrue(info["canView"] and info["canSync"])
        self.assertEqual(info["keyType"],"regular")
        self.assertNotIn("clientToken",info)
        self.req("api/admin/keys",{"label":"试用","keyType":"trial","trialMinutes":15},cookie=self.ac)
        cookie=self.req("api/trial/status",{})[1]["Set-Cookie"].split(";")[0]
        trial=self.req("api/trial/claim",{},cookie=cookie)[0]["secret"]
        logged=self.req("api/auth/verify",{**self.proof(trial),"viewer":False},trial,extra=agent)[0]
        alt=logged["clientToken"]
        self.assertTrue(logged["canView"] and logged["canSync"])
        info=self.req(url,token=alt,extra=agent)[0]
        self.assertEqual(info["keyType"],"trial")
        self.assertNotEqual(proof["keyId"],info["keyId"])
        self.req("api/sync",payload(31),token,extra=agent)
        self.req("api/sync",payload(15),alt,extra=agent)
        for t,n in ((token,31),(alt,15)):
            self.assertEqual(self.req("api/v1/status",token=t,extra=agent)[0]["totalCatches"],n)
            self.assertEqual(self.req("api/v1/snapshot",token=t,extra=agent)[0]["report"]["totals"]["catches"],n)
        self.req("api/admin/keys/"+proof["keyId"]+"/update",{"enabled":False},cookie=self.ac)
        self.req(url,token=token,extra=agent,expect=401)
        self.req("api/v1/desktop-access",token=alt,extra=agent)
        with patch("time.time",return_value=logged["expiresAt"]/1000+2):
            self.req("api/sync",payload(99),alt,extra=agent,expect=403)
            self.req("api/v1/desktop-access",token=alt,extra=agent,expect=403)

    def test_227_migration_existing_view_or_sync_grants_once_and_preserves_spaces(self):
        viewer=self.create(canSync=False)
        sender=self.create(canView=False)
        disabled=self.create(canSync=False,enabled=False)
        expired=self.create(canSync=False,expiresAt=now_ms()+5000)
        self.create(keyType="trial",canSync=False,trialMinutes=12)
        cookie=self.req("api/trial/status",{})[1]["Set-Cookie"].split(";")[0]
        trial=self.req("api/trial/claim",{},cookie=cookie)[0]["secret"]
        sessions=[self.authorize(raw)["clientToken"] for raw in (viewer["secret"],sender["secret"],trial)]
        self.req("api/sync",payload(5),sessions[0],expect=403)
        self.req("api/v1/status",token=sessions[1],expect=403)
        self.req("api/sync",payload(6),sessions[2],expect=403)
        with closing(database(self.path)) as db,db:
            db.execute("DELETE FROM permission_migrations")
            db.execute("UPDATE access_keys SET expires_at=? WHERE key_id=?",(now_ms()-10,expired["key"]["keyId"]))
        initialize(self.path)
        self.req("api/sync",payload(5),sessions[0],expect=403)
        self.req("api/v1/status",token=sessions[1],expect=403)
        self.req("api/sync",payload(6),sessions[2],expect=403)
        initialize(self.path, grant_existing=True)
        agent={"User-Agent":"V1ewMaaPetit/2.2.7"}
        for i,t in enumerate(sessions):
            meta=self.req("api/v1/desktop-access",token=t,extra=agent)[0]
            self.assertTrue(meta["canView"] and meta["canSync"])
            self.assertEqual(meta["keyType"], "regular" if i<2 else "trial")
            self.req("api/sync",payload(i+8),t,extra=agent)
        for i,t in enumerate(sessions):
            self.assertEqual(self.req("api/v1/status",token=t,extra=agent)[0]["totalCatches"],i+8)
        self.req("api/admin/keys/"+viewer['key']['keyId']+"/update",{"canSync":False},cookie=self.ac)
        initialize(self.path, grant_existing=True)
        listing={k["keyId"]:k for k in self.req("api/admin/keys",cookie=self.ac)[0]["keys"]}
        for original in (disabled,expired,viewer):
            self.assertFalse(listing[original['key']['keyId']]['canSync'])
        self.assertFalse(listing[disabled['key']['keyId']]['enabled'])
        self.assertLess(listing[expired['key']['keyId']]['expiresAt'],now_ms())

    def test_proxy_boundary(self):
        self.req("api/snapshot",cookie=self.login(self.viewer),extra={"Host":"foreign.invalid"},expect=400)
        self.server.public_host="app.example.invalid"
        self.server.public_url="https://app.example.invalid"
        headers={"Host":self.server.public_host, "Origin":self.server.public_url}
        _, reply = self.req("admin/login",{"password":self.admin},form=True,extra=headers,expect=303)
        self.assertIn("Secure",reply["Set-Cookie"])
        self.req("admin/login",{"password":self.admin},form=True,expect=403,
                 extra={**headers,"Origin":"http://app.example.invalid"})
        self.req("admin/login",{"password":self.admin},form=True,expect=303,
                 extra={**headers,"Origin":"null","Sec-Fetch-Site":"same-origin"})
        self.req("admin/login",{"password":self.admin},expect=403,form=True,
                 extra={"Origin":"null","Sec-Fetch-Site":"cross-site"})
        self.req("admin/login",{"password":self.admin},expect=403,form=True,extra={"Origin":"null"})

    def test_static_scope(self):
        self.req("admin.html",expect=404)
        self.req("admin/login")
        self.req("admin",expect=303)
        self.req("admin",cookie=self.ac)
        for name in ("admin.js","spaces.js","spaces.css","site.js","site.css","rod.webp"):
            self.req(name)
        self.req("api/admin/keys",{"label":"bad","canView":False},cookie=self.ac,form=True,expect=415)
        self.req("api/snapshot",expect=401)

    def test_log_versions(self):
        cookie = self.login(self.viewer)
        raw, headers = self.req("api/snapshot",cookie=cookie)
        self.assertEqual(headers["Cache-Control"], "no-store")
        self.assertIn("logs",raw)
        same = "api/snapshot?" + urlencode({"key":raw["key"],"logsTag":raw["logsTag"]})
        stable = self.req(same,cookie=cookie)[0]
        self.assertNotIn("logs",stable)
        self.assertNotIn("report",stable)
        self.assertIn("syncedAt",stable)
        self.req("api/sync", {"online":True,"logs":[{"text":"updated"}]}, self.publisher)
        changed = self.req(same, cookie=cookie)[0]
        self.assertEqual(changed["logs"][0]["text"], "updated")
        self.assertNotEqual(changed["logsTag"], raw["logsTag"])
        self.assertEqual(self.req("api/snapshot", cookie=cookie)[0]["logs"][0]["text"],"updated")
        self.req("api/sync", {"online":True,"logs":[]}, self.publisher)
        self.assertEqual(self.req(same, cookie=cookie)[0]["logs"], [])

    def test_first_password_and_revoke(self):
        item = self.create()
        raw, kid = item["secret"],item["key"]["keyId"]
        auth = "api/auth/verify"
        self.assertEqual(self.req("api/auth/challenge", {}, raw)[0], {"step":"setup"})
        self.assertEqual(self.req(auth, {}, raw, expect=401)[0]["error"], "setup_required")
        _, headers = self.req("login",{"password":raw},expect=303,form=True)
        self.assertIsNone(headers.get("Set-Cookie"))
        self.req("api/viewer/login", {"secret":raw,"secondary":self.secondary},expect=401)
        self.req(auth,{"setup":True, "secondary":self.secondary,"confirmation":"different"},raw,expect=400)
        self.req(auth,{"setup":True, "secondary":raw,"confirmation":raw},raw,expect=400)
        for path, body in (("api/v1/status",None),("api/v1/snapshot",None),("api/sync",payload(2)),("api/auth/web-ticket",{})):
            self.req(path,body,raw,expect=401)
        result=self.authorize(raw)
        client=result["clientToken"]
        self.assertNotEqual(client,raw)
        self.assertNotIn(self.secondary,str(result))
        self.req(auth, {"secondary":"a wrong password"},raw,expect=401)
        self.req(auth, {"setup":True,"secondary":self.secondary,"confirmation":self.secondary},raw,expect=409)
        self.req("api/viewer/login", {"secret":raw,"secondary":"wrong-pass"},expect=401)
        self.req("api/v1/status",token=raw,expect=401)
        self.req("api/sync",payload(9),raw,expect=401)
        self.req("api/auth/web-ticket",{},raw,expect=401)
        self.req("api/sync",payload(11),client)
        c=self.login(raw)
        self.req("api/viewer/bind",{"secret":raw},cookie=c,expect=401)
        c2=self.authorize(raw)["clientToken"]
        self.req("api/auth/logout",{},client)
        self.req("api/v1/status",token=client,expect=401)
        self.req("api/v1/status",token=c2)
        old_ticket=self.req("api/auth/web-ticket",{},c2)[0]["ticket"]
        initialize(self.path)
        self.req("api/snapshot",cookie=c)
        self.req("api/v1/status",token=c2)
        with closing(database(self.path)) as db:
            saved=db.execute("SELECT * FROM key_passwords WHERE key_id=?",(kid,)).fetchone()
            self.assertEqual(len(saved["salt"]),16)
            self.assertEqual(len(saved["verifier"]),32)
            self.assertNotIn(self.secondary, "\n".join(db.iterdump()))
            self.assertNotIn(c2, "\n".join(db.iterdump()))
        reset="api/admin/keys/"+kid+"/reset-password"
        self.req(reset,{},cookie=self.ac,expect=400)
        self.req(reset,{"confirm":kid},cookie=self.ac)
        self.req("api/viewer/redeem",{"ticket":old_ticket},expect=401)
        self.req("api/snapshot",cookie=c,expect=401)
        self.req("api/v1/status",token=c2,expect=401)
        self.assertEqual(self.req("api/auth/challenge",{},raw)[0]["step"],"setup")
        self.secondary = secrets.token_hex(16)
        self.assertEqual(self.req("api/v1/status", token=self.authorize(raw)["clientToken"])[0]["totalCatches"],11)

    def test_first_set_race(self):
        raw=self.create()["secret"]
        barrier=threading.Barrier(2)
        def first(password):
            barrier.wait()
            try:
                with closing(database(self.path)) as db, db:
                    self.server.access.authenticate(db,raw,dict(setup=True,secondary=password,confirmation=password),True)
                    return True
            except Problem as error:
                self.assertEqual(error.code,"already_configured")
                return False
        attempts=[secrets.token_hex(12),secrets.token_hex(12)]
        with ThreadPoolExecutor(2) as pool:
            results=list(pool.map(first,attempts))
        self.assertEqual(sum(results),1)
        for password,won in zip(attempts,results):
            self.req("api/auth/verify",{"secondary":password},raw,expect=200 if won else 401)

    def test_trial_lifecycle(self):
        self.server.public_url="https://test.example"
        self.server.public_host="test.example"
        self.server.trust_proxy=True
        def status(ip, cookie=None):
            return self.req("api/trial/status",{},cookie=cookie,extra={"Host":"test.example","X-Real-IP":ip})
        def claim(ip,cookie,code=200):
            return self.req("api/trial/claim",{},cookie=cookie,extra={"Host":"test.example","X-Real-IP":ip},expect=code)
        ip="192.0.2.2"
        data,h=status(ip)
        self.assertFalse(data["available"])
        self.assertIn("HttpOnly",h["Set-Cookie"])
        device=h["Set-Cookie"].split(";")[0]
        claim(ip,device,409)
        self.req("api/trial/claim", {},expect=428)
        self.req("api/admin/keys",{"keyType":"trial","label":"bad","trialMinutes":0},cookie=self.ac,expect=400)
        stock=self.create(keyType="trial",quantity=3,trialMinutes=7,timeText="测试通行 · {剩余}")
        self.assertNotIn("secret",stock)
        self.assertEqual(stock["created"],3)
        claimed,h=claim(ip,device)
        self.assertEqual(h["Cache-Control"],"no-store")
        self.assertEqual(claimed["nextAt"]-claimed["serverTime"],1200000)
        secret=claimed["secret"]
        fresh=status(ip)[1]["Set-Cookie"].split(";")[0]
        claim(ip,fresh,429)
        claim("203.0.113.6",device,429)
        initialize(self.path)
        claim(ip,device,429)
        self.req("api/auth/verify",{},secret,expect=401)
        self.req("api/auth/challenge",{},secret)
        with closing(database(self.path)) as db:
            row=db.execute("SELECT * FROM access_keys WHERE claimed_at IS NOT NULL").fetchone()
            self.assertIsNone(row["started_at"])
            self.assertIsNone(row["expires_at"])
            self.assertNotIn(secret,"\n".join(db.iterdump()))
            self.assertNotIn(ip,"\n".join(db.iterdump()))
            self.assertEqual(db.execute("SELECT count(*) FROM trial_cooldowns").fetchone()[0],2)
        with patch("time.time",return_value=time.time()+45):
            auth=self.authorize(secret)
            self.assertEqual(auth["expiresAt"]-auth["trialStartedAt"],420000)
            self.assertGreaterEqual(auth["trialStartedAt"]-claimed["serverTime"],45000)
            self.assertEqual(auth["keyType"],"trial")
            client=auth["clientToken"]
            c=self.login(secret)
            self.req("api/sync",payload(7),client)
            self.assertEqual(self.req("api/v1/status",token=client)[0]["timeText"],"测试通行 · {剩余}")
            self.assertEqual(self.req("api/v1/snapshot",token=client)[0]["access"]["expiresAt"],auth["expiresAt"])
            self.assertEqual(self.req("api/viewer/keys",cookie=c)[0]["keys"][0]["expiresAt"],auth["expiresAt"])
        with patch("time.time",return_value=auth["expiresAt"]/1000 + .1):
            for path,body in [("api/v1/status",None),("api/v1/snapshot",None),("api/auth/web-ticket",{}),("api/sync",payload(9))]:
                self.assertEqual(self.req(path,body,client,expect=403)[0]["error"],"key_expired")
            self.req("api/snapshot",cookie=c,expect=401)
            self.req("api/auth/challenge",{},secret,expect=403)
            claim(ip,device,429)
        with patch("time.time",return_value=claimed["nextAt"]/1000+1):
            self.assertNotEqual(claim(ip,device)[0]["secret"],secret)

    def test_parallel_claims_single_stock_item(self):
        self.create(keyType="trial",trialMinutes=6)
        def get(n):
            with closing(database(self.path)) as db, db:
                db.execute("BEGIN IMMEDIATE")
                return self.server.access.trial(db,"device"+str(n),"192.0.2."+str(n),True)
        with ThreadPoolExecutor(6) as pool:
            result=list(pool.map(get, range(1,7)))
        self.assertEqual(sum("secret" in v for v in result),1)
        self.assertEqual(sum(v.get("error")=="trial_empty" for v in result),5)

    def test_rate_limit(self):
        for _ in range(8):
            self.req("admin/login",{"password":"wrong"},form=True,expect=303)
        self.req("admin/login",{"password":"wrong"},form=True,expect=429)
        for _ in range(15):
            self.req("api/auth/verify",{},"wrong",expect=401)
        self.req("api/auth/verify",{},"wrong",expect=429)
        self.req("api/sync",payload(3),self.publisher)


if __name__ == "__main__":
    unittest.main()
