"""Release checks for self-hosted web and application sources."""
import ast
import re
import unittest
from html.parser import HTMLParser
from pathlib import Path
from xml.etree import ElementTree
from server import ASSETS

ROOT = Path(__file__).resolve().parents[1]
WEB = ROOT / "web"


class Markup(HTMLParser):
    def __init__(self):
        super().__init__()
        self.ids, self.errors, self.script = [], [], False

    def handle_starttag(self, tag, attrs):
        d = dict(attrs)
        if "id" in d:
            self.ids.append(d["id"])
        if tag == "script":
            self.script = True
            if not d.get("src"):
                self.errors.append("inline script")
        if tag in ("style","base","iframe","object") or any(
                k == "style" or k.startswith("on") for k in d):
            self.errors.append(tag)
        for key in ("src","href","action"):
            if key in d and (d[key].startswith("//") or ":" in d[key]):
                self.errors.append(key)

    def handle_data(self, text):
        if self.script and text.strip():
            self.errors.append("inline script body")

    def handle_endtag(self, tag):
        if tag == "script":
            self.script = False


class ReleaseTest(unittest.TestCase):
    def test_web(self):
        for f in WEB.iterdir():
            if f.suffix not in (".css",".js",".html"):
                continue
            data = f.read_text(encoding="utf-8")
            self.assertNotRegex(data, r"(?i)https?://|@import\b|@font-face\b", f.name)
            if f.suffix == ".html":
                view = Markup()
                view.feed(data)
                self.assertEqual(view.errors, [], f.name)
                self.assertEqual(len(set(view.ids)), len(view.ids), f.name)
            if f.suffix == ".css":
                self.assertEqual(data.count("{"), data.count("}"))
                for value in re.findall(r"url\(([^)]+)\)", data):
                    src = value.strip("'\"")
                    self.assertTrue(src.startswith("#") or src in ASSETS, src)
        code = (WEB / "site.js").read_text(encoding="utf-8")
        self.assertIn("setTimeout(refresh, 2800)", code)
        self.assertIn('window.addEventListener("online"',code)
        self.assertIn("retryFailures",code)
        self.assertIn("fetch(\x60api/snapshot?", code)

    def test_release_manifest(self):
        dockerfile = (ROOT/"Dockerfile").read_text(encoding="utf-8")
        for name in ("server.py", "dashboard_keys.py", "fishing_report.py"):
            ast.parse((ROOT/name).read_text(encoding="utf-8"))
            self.assertIn(name,dockerfile)
        for name in ASSETS:
            self.assertGreater((WEB/name).stat().st_size,0)
        self.assertNotIn("COPY . ",dockerfile)
        self.assertIn("USER ",dockerfile)

    def test_android_notification_adapts_to_host(self):
        main = ROOT / "flutter-app/android/app/src/main"
        attr = "{http://schemas.android.com/apk/res/android}"
        application = ElementTree.parse(main / "AndroidManifest.xml").find("application")
        self.assertEqual(application.get(attr+"icon"), "@mipmap/vmp_yunguo")
        self.assertEqual(application.find("activity").get(attr+"icon"),application.get(attr+"icon"))
        self.assertEqual(application.get(attr+"logo"),"@drawable/yunguo")
        self.assertEqual(application.get(attr+"roundIcon"), application.get(attr+"icon"))
        self.assertEqual(application.find("service").get(attr+"icon"), application.get(attr+"icon"))
        icon = ElementTree.parse(main/"res/mipmap-anydpi/vmp_yunguo.xml")
        self.assertEqual(icon.find("foreground/inset").get(attr+"drawable"), "@drawable/yunguo")
        self.assertEqual(icon.find("monochrome/inset").get(attr+"drawable"), "@drawable/stat_notify_yunguo")
        self.assertEqual((main/"res/drawable-nodpi/yunguo.png").read_bytes(),
                         (ROOT/"flutter-app/assets/yunguo.png").read_bytes())
        self.assertEqual(ElementTree.parse(main/"res/values/launcher_icons.xml").find("item").text,
                         "@mipmap/vmp_yunguo")
        for xml in (main / "res/layout").glob("notice*.xml"):
            for element in ElementTree.parse(xml).iter():
                if element.tag != "ImageView":
                    self.assertNotIn(attr+"background", element.attrib, xml.name)
                    self.assertNotIn(attr+"textColor", element.attrib, xml.name)
        styles = (main / "res/values/notice_styles.xml").read_text(encoding="utf-8")
        self.assertIn("@android:style/TextAppearance.Material.Notification.Title", styles)
        self.assertNotIn("android:textColor", styles)
        card = (main/"java/org/petitplanet/fishing/NotificationCard.java").read_text(encoding="utf-8")
        self.assertNotIn(".setTextColor(", card)
        self.assertIn("FishBadge.draw(", card)
        service=(main/"java/org/petitplanet/fishing/FishingMonitorService.java").read_text(encoding="utf-8")
        self.assertIn("setSmallIcon(R.drawable.stat_notify_yunguo)",service)
        self.assertNotIn("setLargeIcon(",service+card)

    def test_android_manifest(self):
        main = ROOT / "flutter-app/android/app/src/main"
        for path in main.rglob("*.xml"):
            ElementTree.parse(path)
        xml = ElementTree.parse(main / "AndroidManifest.xml")
        attr = "{http://schemas.android.com/apk/res/android}"
        perms = {v.get(attr + "name") for v in xml.findall("uses-permission")}
        for name in ("INTERNET", "FOREGROUND_SERVICE", "FOREGROUND_SERVICE_DATA_SYNC", "POST_NOTIFICATIONS"):
            self.assertIn("android.permission." + name, perms)
        service = xml.find("application/service")
        self.assertEqual(service.get(attr + "foregroundServiceType"), "dataSync")
        self.assertEqual(service.get(attr + "exported"), "false")
        self.assertEqual(xml.find("application").get(attr + "usesCleartextTraffic"), "false")
