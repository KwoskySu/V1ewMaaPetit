"""Windows client transport, DPAPI vault and read-only MaaPetit discovery."""
import concurrent.futures
import http.client
import gzip
import io
import ssl
from functools import lru_cache
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import webbrowser
import winreg
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from urllib.parse import quote, urlsplit

import psutil
import pythoncom
import win32api
import win32crypt
import win32file

if not getattr(sys, "frozen", False):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from publisher import native_get, summarize
from sync_worker import AccountSource, DashboardConnection, HEARTBEAT_SECONDS, POLL_SECONDS, read_prices


DEFAULT_SITE = "http://127.0.0.1:8787"
RUN_KEY = r"Software\Microsoft\Windows\CurrentVersion\Run"
RUN_NAME = "V1ewMaaPetitLegacy"
APP_DIR = Path(os.environ["LOCALAPPDATA"]) / "V1ewMaaPetitLegacy"


class ApiError(Exception):
    def __init__(self, status_code):
        self.code = status_code
        super().__init__({401: "秘钥无效或已轮换", 403: "权限不足、已禁用或过期", 404: "服务器未提供新版接口",
                          429: "请求过于频繁，稍后再试"}.get(status_code, "服务暂时不可用"))


def site_url(value):
    target = urlsplit(value.strip().rstrip("/"))
    if (not target.hostname or target.username is not None or target.password is not None
            or target.query or target.fragment or not 0 < (target.port if target.port is not None else 443) < 65536
            or not (target.scheme == "https" or (target.scheme == "http" and target.hostname == "127.0.0.1"))):
        raise ValueError("请输入 HTTPS 看板地址，本机测试可用 127.0.0.1")
    if not target.path:
        target = target._replace(path="/fishing")
    return target.geturl()


@lru_cache(maxsize=1)
def tls_context():
    # Use the Windows trust store and keep hostname verification enabled.
    return ssl.create_default_context()


class ApiPool:
    """Bounded direct HTTP/1.1 sockets. No proxy settings, cookies or credentials in the pool."""
    def __init__(self):
        self.lock = threading.Lock()
        self.idle = []

    def take(self, target):
        origin = target.scheme, target.hostname, target.port
        now = time.monotonic()
        with self.lock:
            while self.idle and now - self.idle[0][0] > 40:
                self.idle.pop(0)[2].close()
            for i in range(len(self.idle) - 1, -1, -1):
                if self.idle[i][1] == origin:
                    return self.idle.pop(i)[2]
        if target.scheme == "https":
            return http.client.HTTPSConnection(target.hostname, target.port, timeout=5, context=tls_context())
        return http.client.HTTPConnection(target.hostname, target.port, timeout=5)

    def give_back(self, target, conn):
        if conn.sock is None:
            return
        with self.lock:
            if len(self.idle) >= 8:
                self.idle.pop(0)[2].close()
            self.idle.append((time.monotonic(), (target.scheme, target.hostname, target.port), conn))


network = ApiPool()


def request(profile, route, post=False):
    target = urlsplit(site_url(profile["site"]))
    headers = {"Authorization": "Bearer " + profile["secret"], "User-Agent": "PetitFishing/1",
               "Content-Type": "application/json", "Accept": "application/json", "Accept-Encoding": "gzip"}
    for attempt in range(2):
        conn = network.take(target)
        try:
            body = json.dumps(post if isinstance(post, dict) else {}).encode() if post else None
            conn.request("POST" if post else "GET", target.path + "/api/" + route, body, headers)
            with conn.getresponse() as res:
                if res.status != 200 or res.headers.get_content_type() != "application/json":
                    raise ApiError(res.status)
                raw = res.read(131073)
                if len(raw) > 131072:
                    raise ValueError("响应过大")
                if res.getheader("Content-Encoding") == "gzip":
                    with gzip.GzipFile(fileobj=io.BytesIO(raw)) as stream:
                        raw = stream.read(131073)
                    if len(raw) > 131072:
                        raise ValueError("响应过大")
                result = json.loads(raw)
            network.give_back(target, conn)
            return result
        except (OSError, http.client.HTTPException) as exc:
            conn.close()
            # A reused idle socket can be closed by the edge. Retry only safe reads.
            if post or attempt or isinstance(exc, ssl.SSLCertVerificationError):
                raise
        except Exception:
            conn.close()
            raise


def verify(site, secret, alias="", *, secondary="", confirmation=None):
    profile = {"site": site_url(site), "secret": secret.strip(), "alias": alias.strip()[:48]}
    if not profile["secret"] or len(profile["secret"]) > 256 or not profile["secret"].isascii() or not profile["secret"].isprintable():
        raise ValueError("请输入有效的秘钥")
    info = request(profile, "auth/verify", {"secondary":secondary, "setup":confirmation is not None,
                                            "confirmation":confirmation})
    if not info["valid"] or not (info["canSync"] or info["canView"]):
        raise ApiError(403)
    profile.update({k: info[k] for k in ("keyId", "canView", "canSync", "label")})
    profile["secret"] = info["clientToken"]
    return profile


def open_web(profile):
    ticket = request(profile, "auth/web-ticket", True)["ticket"]
    if not webbrowser.open(profile["site"] + "/connect#ticket=" + quote(ticket, safe="")):
        raise OSError("Browser unavailable")


class Vault:
    def __init__(self, directory=APP_DIR):
        self.path = Path(directory) / "profiles.dat"

    def read(self):
        if not self.path.exists():
            return {"profiles": [], "capture": {}}
        data = win32crypt.CryptUnprotectData(self.path.read_bytes(), None, None, None, 1)[1]
        return json.loads(data.decode("utf-8"))

    def save(self, value):
        encoded = json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode()
        encrypted = win32crypt.CryptProtectData(encoded, "Petit Planet Fishing", None, None, None, 1)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=self.path.parent)
        try:
            with os.fdopen(fd, "wb") as out:
                out.write(encrypted)
                out.flush()
                os.fsync(out.fileno())
            os.replace(tmp, self.path)
        finally:
            if os.path.isfile(tmp):
                os.unlink(tmp)


def auto_start(enabled=None):
    if enabled is None:
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, RUN_KEY) as key:
                return bool(winreg.QueryValueEx(key, RUN_NAME)[0])
        except FileNotFoundError:
            return False
    with winreg.CreateKeyEx(winreg.HKEY_CURRENT_USER, RUN_KEY, access=winreg.KEY_SET_VALUE) as key:
        if enabled:
            args = [sys.executable] if getattr(sys, "frozen", False) else [
                str(Path(sys.executable).with_name("pythonw.exe")), str(Path(__file__).with_name("client.py"))]
            winreg.SetValueEx(key, RUN_NAME, 0, winreg.REG_SZ, subprocess.list2cmdline(args + ["--background"]))
        else:
            try:
                winreg.DeleteValue(key, RUN_NAME)
            except FileNotFoundError:
                pass
    return enabled


@dataclass
class Ledger:
    key: str
    label: str
    days: int
    updated: str
    active: bool
    path: Path = None

    @property
    def description(self):
        return ("运行中 · " if self.active else "") + (self.label or "未命名账本") + f" · {self.days} 天 · {self.updated[:16].replace('T', ' ')}"


@dataclass
class Discovery:
    root: Path
    port: int
    ports: list
    ledgers: list
    running_path: bool


def installed_roots():
    running = []
    for p in psutil.process_iter(["name", "exe"]):
        if (p.info["name"] or "").lower() in ("maapetit.exe", "maapetit") and p.info["exe"]:
            running.append(Path(p.info["exe"]).parent)
    common = [Path(sys.executable).parent, Path.cwd()]
    for drive in win32api.GetLogicalDriveStrings().strip("\0").split("\0"):
        if win32file.GetDriveType(drive) == win32file.DRIVE_FIXED:
            common.append(Path(drive))
    home = Path.home()
    common.extend([home, home / "Desktop", home / "Downloads", Path(os.environ["LOCALAPPDATA"]),
                   Path(os.environ["PROGRAMFILES"]), Path(os.environ["LOCALAPPDATA"]) / "Programs"])
    candidates = running + [p / name for p in common for name in ("MaaPetit", "")]
    return running, list(dict.fromkeys(p for p in candidates if (p / "config/mxu-MaaPetit.json").is_file()))


def local_json(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def local_ledgers(root):
    result = {}
    folder = root / "config/fishing_stats"
    for path in folder.rglob("*.json"):
        if ".new-catches-backup-" in path.name or ".migrated-" in path.name:
            continue
        try:
            if not path.resolve().is_relative_to(folder.resolve()):
                continue
            raw = local_json(path)
            if raw.get("scope") != "fishing_stats" or not raw.get("account_key"):
                continue
            days = raw.get("days") or {}
            latest = max((session for d in days.values() for session in d.get("sessions", [])),
                         key=lambda row: str(row.get("started_at") or ""), default={})
            k = str(raw["account_key"])
            entry = Ledger(k, k, len(days), str(raw.get("updated_at") or ""), latest.get("status") == "running", path)
            if k not in result or entry.updated > result[k].updated:
                result[k] = entry
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            continue
    return result


def probe(port):
    try:
        if native_get(port, "heartbeat", timeout=.45).get("ok") is True:
            payload = native_get(port, "fishing-stats", timeout=4)
            if payload.get("stats", {}).get("scope") == "fishing_stats":
                return port, payload
    except (OSError, http.client.HTTPException, TypeError, ValueError, AttributeError):
        pass
    return None

def discover(manual=None):
    running, roots = installed_roots()
    if manual:
        root = Path(manual).expanduser().resolve()
        if not (root / "config").is_dir():
            raise ValueError("请选择含 config 目录的 MaaPetit 根目录")
    else:
        if not roots:
            raise ValueError("未定位 MaaPetit，请选择安装目录")
        root = roots[0]
    try:
        port = int(local_json(root / "config/mxu-MaaPetit.json").get("settings", {}).get("webServerPort", 12701))
        if not 1 <= port <= 65535:
            port = 12701
    except (OSError, TypeError, ValueError, AttributeError):
        port = 12701
    files = local_ledgers(root)
    ports = list(dict.fromkeys([port, *range(12701, 12709)]))
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        apps = [v for v in pool.map(probe, ports) if v]
    choices = []
    if apps:
        def score(candidate):
            p, data = candidate
            keys = {a.get("key") for a in data.get("accounts", [])}
            return (len(keys.intersection(files)), p == port)
        best_port, response = max(apps, key=score)
        for a in response.get("accounts", []):
            key = a.get("key")
            if not key or (files and key not in files):
                continue
            item = files.get(key, Ledger(key, key, a.get("days_count", 0), str(a.get("updated_at") or ""), False))
            item.label = a.get("label") or key
            choices.append(item)
        if choices or not files:
            port = best_port
    if not choices:
        choices = list(files.values())
    # 'selected_key' can be the first (inactive) ledger in the UI.
    choices.sort(key=lambda it: (it.active, it.updated, it.days), reverse=True)
    return Discovery(root, port, [v[0] for v in apps], choices, root in running)


def ledger_log_owner(ledgers):
    # The MaaPetit log endpoint is process-wide. Do not attribute the same stream
    # to an unrelated ledger chosen manually for historical reports.
    active = [row.key for row in ledgers.values() if row.active]
    if active:
        return active[0] if len(active) == 1 else None
    latest = max(ledgers.values(), key=lambda row: (row.updated, row.days), default=None)
    return latest.key if latest else None


class Capture:
    def __init__(self, profile, config, notify):
        self.profile, self.config = profile.copy(), config.copy()
        self.stop_event = threading.Event()
        self.notify = notify
        self.thread = threading.Thread(target=self.run, name="MaaPetit collector", daemon=True)

    def start(self):
        if not self.profile["canSync"]:
            raise ValueError("当前秘钥未授权上报")
        self.thread.start()

    def stop(self):
        self.stop_event.set()

    def run(self):
        pythoncom.CoInitialize()
        dashboard = None
        try:
            source = AccountSource(self.config)
            dashboard = DashboardConnection(site_url(self.profile["site"]), self.profile["secret"])
            previous = published = None
            sent_at = failures = 0
            local_check = 0
            offline = None
            last_versions = object()
            owner = None
            while not self.stop_event.is_set():
                started = time.monotonic()
                try:
                    sample = source.sample()
                    report = source.report if sample["online"] else None
                    if not sample["online"] and started - local_check >= HEARTBEAT_SECONDS:
                        local_check = started
                        path = local_ledgers(source.root).get(source.account_key)
                        if path and path.path:
                            raw = local_json(path.path)
                            if raw.get("account_key") == source.account_key and raw.get("days"):
                                candidate = summarize({"stats": raw}, read_prices(source.root))
                                if candidate["days"]:
                                    offline = candidate
                    if not sample["online"]:
                        report = offline
                    else:
                        offline = None
                    if sample["online"] and source.versions != last_versions:
                        owner = ledger_log_owner(local_ledgers(Path(self.config["maa_root"])))
                        last_versions = source.versions
                    other_account = bool(sample["online"] and owner != self.config["account_key"])
                    if other_account:
                        sample = {"online": True, "running": False, "logs": []}
                    if sample["online"] and source.report_failed:
                        # Never publish logs from a different active account while the selected ledger is unavailable.
                        sample = {"online": False, "running": None, "logs": None}
                    if self.stop_event.is_set():
                        break
                    changed = report and report["version"] != published
                    if changed or previous != sample or started - sent_at >= HEARTBEAT_SECONDS or failures:
                        outgoing = {k: sample[k] for k in ("online", "running", "logs")}
                        if changed:
                            outgoing["report"] = report
                        published = dashboard.send(outgoing)
                        if changed and published != report["version"]:
                            raise ValueError("未确认报表版本")
                        previous, sent_at, failures = sample, time.monotonic(), 0
                        state = "采集正常" if sample["online"] else "账本暂不可用" if source.report_failed else "MaaPetit 离线，等待重连"
                        if other_account and sample["online"]:
                            state = "已同步指定账本，未混入其他账号的实时日志"
                        self.notify(state + " · " + datetime.now().strftime("%H:%M:%S"))
                except Exception as exc:
                    failures += 1
                    if isinstance(exc, RuntimeError) and str(exc).endswith(("401", "403")):
                        self.notify("授权失效，已停止上报，请重新验证", True)
                        break
                    self.notify("连接暂不可用，正在重试 · " + str(failures))
                delay = min(8, 2 * failures) if failures else max(.1, POLL_SECONDS - (time.monotonic() - started))
                self.stop_event.wait(delay)
        except Exception:
            self.notify("采集启动失败，请检查路径与秘钥", True)
        finally:
            if dashboard:
                dashboard.client.close()
            pythoncom.CoUninitialize()
