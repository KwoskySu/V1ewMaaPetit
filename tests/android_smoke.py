"""Opt-in end-to-end test for an empty AVD named PetitFishingIsolated. No production data."""
import argparse
import base64
import datetime
import ipaddress
import secrets
import ssl
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from server import DashboardServer, Handler, json_response, store_upload, transaction
from test_dashboard import payload


def tls(state):
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    name = x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME, "PetitFishingIsolated")])
    now = datetime.datetime.now(datetime.timezone.utc)
    cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key())
            .serial_number(x509.random_serial_number()).not_valid_before(now - datetime.timedelta(days=2))
            .not_valid_after(now + datetime.timedelta(days=2))
            .add_extension(x509.BasicConstraints(ca=True, path_length=None), critical=True)
            .add_extension(x509.SubjectAlternativeName([x509.IPAddress(ipaddress.ip_address("127.0.0.1"))]), False)
            .sign(key, hashes.SHA256()))
    path = state / "temporary.pem"
    path.write_bytes(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                       serialization.NoEncryption()) + cert.public_bytes(serialization.Encoding.PEM))
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(path)
    return context, base64.urlsafe_b64encode(cert.public_bytes(serialization.Encoding.DER)).decode().rstrip("=")


class TestOnlyHandler(Handler):
    def post(self, db, route, data):
        if route in ("api/test/next", "api/test/offline"):
            row = self.credentials(db, "sync", permission="can_sync")
            event = payload(13, "next")
            if route.endswith("offline"):
                event = {"online": False}
            else:
                day = next(iter(event["report"]["days"].values()))
                day["sessions"][0]["lastCatch"]["cast"] = 411
            store_upload(db, event, row["key_id"])
            return json_response({"ok": True})
        return super().post(db, route, data)


def run():
    parser = argparse.ArgumentParser()
    parser.add_argument("--adb", required=True)
    parser.add_argument("--port", default="5043")
    parser.add_argument("--serial", default="emulator-5680")
    parser.add_argument("--check-public", action="store_true", help="Test the public downloads index without credentials")
    args = parser.parse_args()

    def adb(*params, timeout=90):
        p = subprocess.run([args.adb, "-P", args.port, "-s", args.serial, *params], capture_output=True,
                           timeout=timeout, encoding="utf-8", errors="replace")
        if p.returncode:
            raise RuntimeError((p.stderr + p.stdout)[:400])
        return p.stdout.strip()

    if not args.serial.startswith("emulator-") or adb("emu", "avd", "name").splitlines()[0] != "PetitFishingIsolated":
        raise RuntimeError("Requires a fresh, isolated PetitFishingIsolated emulator")
    if adb("shell", "getprop", "sys.boot_completed") != "1":
        raise RuntimeError("AVD not ready")
    app = ROOT / "mobile-app/app/build/outputs/apk"
    print(adb("install", "-r", "-g", str(app / "debug/app-debug.apk")))
    print(adb("install", "-r", "-t", str(app / "androidTest/debug/app-debug-androidTest.apk")))
    with tempfile.TemporaryDirectory() as tmp:
        state = Path(tmp)
        context, cert = tls(state)
        with DashboardServer(0, state) as server:
            server.RequestHandlerClass = TestOnlyHandler
            server.socket = context.wrap_socket(server.socket, server_side=True)
            a, b = secrets.token_hex(16), secrets.token_hex(16)
            with transaction(server.database, True) as db:
                for letter, token, n in (("A", a, 12), ("B", b, 24)):
                    item = server.access.manage(db, "create", {"label":"Test-"+letter,"secret":token,"canSync":True})
                    store_upload(db, payload(n), item["key"]["keyId"])
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            port = str(server.server_port)
            try:
                adb("reverse", "tcp:" + port, "tcp:" + port)
                result = adb("shell", "am", "instrument", "-w", "-r",
                             "-e", "checkPublic", "yes" if args.check_public else "no",
                             "-e", "port", port, "-e", "certificate", cert, "-e", "a", a, "-e", "b", b,
                             "org.petitplanet.fishing.test/org.petitplanet.fishing.FishingSmoke", timeout=135)
                print(result.replace(a, "[test]").replace(b, "[test]")[:1300])
                if "PASS:" not in result or "INSTRUMENTATION_CODE: -1" not in result:
                    raise SystemExit(1)
            finally:
                server.shutdown()
                adb("reverse", "--remove", "tcp:" + port)


if __name__ == "__main__":
    run()
