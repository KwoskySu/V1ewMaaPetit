"""Public landing page and installer delivery. All HTTP calls use a loopback test server."""

import hashlib
import re
import gzip
import http.client
import json
from pathlib import Path
import tempfile
import threading
import unittest
from contextlib import closing
from urllib.parse import urljoin

from server import DashboardServer, PACKAGES, PART_BYTES, checked_url

PUBLIC_HOST="fish.example.org"


class HomeTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.work = tempfile.TemporaryDirectory()
        cls.installers = Path(cls.work.name) / "artifacts"
        cls.installers.mkdir()
        for name in PACKAGES:
            (cls.installers/name).write_bytes((name.encode()+b"-fixture-")*27301)
        cls.server = DashboardServer(0, Path(cls.work.name)/"state",public_url="https://"+PUBLIC_HOST,
                                     downloads=cls.installers)
        cls.thread = threading.Thread(target=cls.server.serve_forever, args=(.02,), daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.thread.join(2)
        cls.server.server_close()
        cls.work.cleanup()

    def read(self, path, method="GET", **headers):
        with closing(http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=10)) as c:
            c.request(method, path, headers={"Host": PUBLIC_HOST, "X-Forwarded-Proto": "https", **headers})
            res = c.getresponse()
            return res.status, res.headers, res.read()

    def test_domain(self):
        code, headers, body = self.read("/")
        self.assertEqual(code, 200)
        self.assertIn("no-transform", headers["Cache-Control"])
        self.assertIn(b"/fishing/source",body)
        self.assertEqual(self.read("/fishing/source")[1]["Location"], self.server.source_url)
        self.assertEqual(self.read("/", Host="other.example")[0], 400)
        self.assertIn("default-src 'self'", headers["Content-Security-Policy"])
        self.assertEqual(body, self.read("/fishing/home")[2])
        self.assertIn(b'href="/fishing/"', body)
        self.assertIn(b'id="downloads"', body)
        self.assertIn(b'href="/fishing/maapetit"',body)
        self.assertEqual(self.read('/fishing/maapetit?url=untrusted')[1]["Location"],"https://github.com/architect9331/MaaPetit")
        page = body.decode("utf-8")
        for copy in ("星布谷地 MAA", "钓鱼看板", "仅同步钓鱼数据", "看板服务器", "不收集或上传与钓鱼无关的本机数据"):
            self.assertIn(copy, page)
        self.assertEqual(self.read('/fishing/')[1]["Location"], "/fishing/login")
        self.assertEqual(self.read('/admin')[1]["Location"], "/fishing/admin")
        self.assertEqual(self.read('/api/v1/status')[0], 401)
        self.assertEqual(self.read('/fishing/api/v1/status')[0], 401)
        self.assertEqual(self.read('/healthz')[0], 200)
        self.assertEqual(self.read('/', **{'X-Forwarded-Proto':'http'})[1]['Location'], "https://" + PUBLIC_HOST + "/")
        self.assertEqual(self.read('/fishing/downloads/server.json')[0], 404)
        self.assertEqual(self.read('/fishing/downloads/../server.py')[0], 404)

    def test_site_artwork(self):
        web = self.server.web
        for name, route in (('home.html', '/'), ('home.html', '/fishing/home'),
                            ('index.html', '/fishing/'), ('login.html', '/fishing/login'),
                            ('admin.html', '/fishing/admin'), ('admin-login.html', '/fishing/admin/login')):
            with self.subTest(route=route):
                page = web.files[name].decode()
                self.assertNotIn('rod.webp', page)
                for tag, asset in (('link rel="icon" href', 'viewmaapetit.png'),
                                   ('link rel="apple-touch-icon" href', 'apple-touch-icon.png'),
                                   ('img class="brand-emblem" src', 'viewmaapetit.png')):
                    refs = re.findall('<' + tag + '="([^"]+)"', page)
                    self.assertEqual(len(refs), 1)
                    self.assertEqual(urljoin(route, refs[0]), f'/fishing/{asset}?v={web.versions[asset]}')

        for prefix in ('/', '/fishing/'):
            for name, mime in (('favicon.ico', 'image/x-icon'), ('apple-touch-icon.png', 'image/png')):
                code, headers, body = self.read(prefix + name)
                self.assertEqual((code, headers.get_content_type(), body), (200, mime, web.files[name]))
                self.assertEqual(self.read(prefix + name, 'HEAD')[2], b'')
            self.assertEqual(self.read(prefix + 'favicon.svg')[1]['Location'], '/fishing/viewmaapetit.png')

    def test_public_assets_and_private_pages(self):
        for route in ("/", "/fishing/login", "/fishing/admin/login"):
            code, headers, body = self.read(route)
            self.assertEqual(code, 200)
            self.assertIn(b"common.js?v=", body)
            self.assertNotIn(b"site.js", body)
            self.assertNotIn(b"<style", body)
            if route != "/":
                self.assertEqual(headers["Cache-Control"], "no-store")
        content = self.read("/")[2].decode()
        for path in re.findall(r'(?:href|src)="(/fishing/[^"]+\?v=[0-9a-f]+)"', content):
            code, h, data = self.read(path, **{"Accept-Encoding": "gzip"})
            self.assertEqual(code, 200)
            self.assertIn("immutable", h["Cache-Control"])
            if "/downloads/" in path:
                self.assertIn("attachment", h["Content-Disposition"])
                continue
            if path.split("?")[0].endswith((".css", ".js")):
                self.assertEqual(h["Content-Encoding"], "gzip")
                data = gzip.decompress(data)
            self.assertTrue(hashlib.sha256(data).hexdigest().startswith(path.split("?v=")[1]))
            code, _, body = self.read(path, **{"If-None-Match": h["ETag"]})
            self.assertEqual((code, body), (304, b""))
        for route in ("/fishing/api/v1/status", "/fishing/api/snapshot", "/fishing/api/admin/keys"):
            code, headers, _ = self.read(route)
            self.assertEqual(code, 401)
            self.assertEqual(headers["Cache-Control"], "no-store")
        self.assertNotIn("immutable", self.read("/fishing/site.css?v=old")[1]["Cache-Control"])
        self.assertIsNone(self.read("/fishing/site.css", **{"Accept-Encoding":"gzip;q=0"})[1].get("Content-Encoding"))

    def test_lite_page_does_not_redirect_or_require_artwork_and_catalog(self):
        for route in ("/downloads", "/downloads/", "/fishing/downloads", "/fishing/downloads/"):
            code, h, page = self.read(route, **{"Accept-Encoding":"gzip"})
            self.assertEqual(code, 200)
            self.assertIn("no-transform", h["Cache-Control"])
            self.assertEqual(h["Content-Encoding"], "gzip")
            self.assertIn("default-src 'self'", h["Content-Security-Policy"])
            self.assertLess(len(page), 4800)
            html = gzip.decompress(page).decode()
            self.assertIn("downloads.js?v=",html)
            self.assertNotIn("site.css",html)
            self.assertNotIn("common.js",html)
            self.assertNotIn(".webp",html)
            self.assertNotIn("{{",html)
            self.assertEqual(self.read(route, **{"If-None-Match":h["ETag"]})[0],304)
            self.assertEqual(html.count("data-parts="), len(self.server.packages))
            for _, meta in self.server.packages.values():
                self.assertIn(meta["url"]+"?v="+meta["sha256"][:20],html)
                self.assertIn(meta["sha256"],html)
        self.assertIn(b"/fishing/downloads/",self.read("/")[2])

    def test_reassembled_downloads_and_immutable_version_rules(self):
        entries = json.loads(self.read("/fishing/api/downloads")[2])
        if not entries:
            self.skipTest("Installers are built separately")
        for name,meta in entries.items():
            self.assertNotIn("_parts",meta)
            path="/fishing/downloads/parts/"+meta["sha256"]+"/"
            digest=hashlib.sha256()
            hints=[]
            count=(meta["bytes"]+PART_BYTES-1)//PART_BYTES
            for i in range(count):
                url=path+str(i)+".bin"
                code,h,part=self.read(url)
                self.assertEqual(code,200)
                self.assertEqual(h.get_content_type(),"application/octet-stream")
                self.assertIn("immutable",h["Cache-Control"])
                self.assertIn("no-transform",h["Cache-Control"])
                self.assertNotIn("Set-Cookie",h)
                self.assertEqual(len(part),min(PART_BYTES,meta["bytes"]-i*PART_BYTES))
                piece_hash=hashlib.sha256(part).hexdigest()
                self.assertEqual(h["ETag"],'"'+piece_hash+'"')
                hints.append(piece_hash[:24])
                digest.update(part)
                if not i:
                    self.assertEqual(self.read(url,**{"If-None-Match":h["ETag"]})[0],304)
                    self.assertEqual(self.read(url,"HEAD")[1]["Content-Length"],str(len(part)))
            self.assertEqual(digest.hexdigest(),meta["sha256"], name)
            for route in ("/", "/downloads"):
                self.assertIn('data-parts="'+"".join(hints)+'"', self.read(route)[2].decode())
            for bad in (str(count),"-1","0.1","9999999999","../1","00"):
                self.assertEqual(self.read(path+bad+".bin")[0],404)
        self.assertEqual(self.read("/fishing/downloads/parts/"+"0"*64+"/0.bin")[0],404)

    def test_package_bytes(self):
        entries = json.loads(self.read('/fishing/api/downloads')[2])
        if not entries:
            self.skipTest("Client packages are built separately from the sources")
        self.assertEqual(set(entries), {"windows","android"})
        self.assertEqual(entries["android"]["version"],"2.2.6")
        self.assertEqual(entries["windows"]["version"],"2.2.7")
        self.assertEqual(entries["android"]["filename"],"V1ewMaaPetit.apk")
        self.assertEqual(entries["android"]["build"],17)
        self.assertEqual(entries["windows"]["build"],18)
        self.assertIn("应用内下载",entries["android"]["releaseNotes"])
        self.assertIn("账本采集",entries["windows"]["releaseNotes"])
        self.assertIn("自动重连",entries["windows"]["releaseNotes"])
        for page in ("/", "/downloads", "/fishing/home", "/fishing/downloads/"):
            text = self.read(page)[2].decode()
            self.assertEqual(text.count('class="client-version">2.2.6'),1)
            self.assertEqual(text.count('class="client-version">2.2.7'),1)
            self.assertIn("Windows 必须更新",text)
            self.assertEqual(entries["windows"]["minimumVersion"],"2.2.7")
            self.assertTrue(entries["windows"]["mandatory"])
            self.assertNotIn("mandatory",entries["android"])
            self.assertIn("鱼塘河钓",text)
            self.assertIn("今日鱼塘",text)
            self.assertIn("待机中", text)
            self.assertIn("自动重连",text)
            self.assertIn("覆盖安装",text)
            self.assertNotIn("更新后请重新开启常驻通知",text)
        for name,(platform, mime, project) in PACKAGES.items():
            meta = entries[platform]
            path = self.installers / name
            size = path.stat().st_size
            self.assertEqual(size, meta['bytes'])
            status, h, data = self.read(meta['url'], "HEAD")
            self.assertEqual((status, int(h['Content-Length']), data), (200, size, b''))
            self.assertEqual(h.get_content_type(), mime)
            self.assertIn("attachment", h["Content-Disposition"])
            self.assertEqual(h["Accept-Ranges"], "bytes")
            with path.open('rb') as artifact:
                code, headers, raw = self.read(meta['url'], Range="bytes=10-109")
                artifact.seek(10)
                self.assertEqual((code,raw),(206,artifact.read(100)))
                self.assertEqual(headers['Content-Range'], f"bytes 10-109/{size}")
                artifact.seek(-127, 2)
                self.assertEqual(self.read(meta['url'], Range="bytes=-127")[2], artifact.read())
            self.assertEqual(self.read(meta['url'], Range="bytes=100-1")[0], 416)
            response = self.read(meta["url"])
            self.assertEqual(response[0], 200)
            self.assertEqual(hashlib.sha256(response[2]).hexdigest(), meta["sha256"])
            self.assertEqual(meta["sha256"], hashlib.sha256(path.read_bytes()).hexdigest())


    def test_clean_checkout_and_download_qr(self):
        for bad in ("https://user@host.example", "http://host.example", "https://a.example/prefix", "https://a.example?t=1"):
            with self.assertRaises(ValueError):
                checked_url(bad, origin=True)
        with tempfile.TemporaryDirectory() as tmp:
            folder=Path(tmp)
            with DashboardServer(0,folder/"state",downloads=folder/"empty") as srv:
                self.assertEqual(srv.server_address[0],"127.0.0.1")
                self.assertIsNone(srv.download_qr)
                self.assertFalse(srv.packages)
                for name in ("home.html","downloads.html"):
                    page=srv.web.files[name].decode()
                    self.assertEqual(page.count("尚未提供安装包"),2)
                    self.assertNotIn("download=\"V1ewMaaPetit",page)
                self.assertTrue((srv.database.parent/"管理员口令.txt").is_file())
        value = json.loads(self.read("/fishing/api/download-qr")[2])["matrix"]
        if value is not None:
            self.assertTrue(len(value)>20 and all(len(line)==len(value) for line in value))
            self.assertTrue(all(set(line)<={"0","1"} for line in value))
