"""Windows sync entry point for MaaPetit's account-specific fishing ledgers."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import gzip
import http.client
import ipaddress
import json
import logging
import msvcrt
import os
import socket
import threading
import time
from logging.handlers import RotatingFileHandler
from pathlib import Path
from urllib.parse import urlencode, urlsplit

from publisher import MaaPetitSource, display_logs, native_get, summarize


POLL_SECONDS = 1.0
HEARTBEAT_SECONDS = 6
# Optional external DNS fallback. The operator must explicitly opt in a hostname.
DIRECT_HOSTS = {h.strip().lower() for h in os.environ.get("VMP_DIRECT_HOSTS", "").split(",") if h.strip()}


def read_prices(root):
    path = root / "resource" / "data" / "material_prices.json"
    try:
        catalog = json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        logging.warning("MaaPetit price catalog unavailable")
        return {}
    prices = {}
    for item in catalog.get("items", []):
        if item.get("category") != "aquatic":
            continue
        values = item.get("sellPrices") or []
        if len(values) not in (1, 3) or any(type(v) not in (int, float) or v < 0 for v in values):
            continue
        prices[item["name"]] = {
            "stars": values * 3 if len(values) == 1 else values,
            "cook": "any_fish" in (item.get("cookingTags") or []),
            "quality": {2: "purple", 3: "gold"}.get(item.get("quality"), "normal"),
        }
    return prices


def read_report(port, account_key, root=None):
    route = "fishing-stats"
    if account_key:
        route += "?" + urlencode({"accountKey": account_key})
    raw = native_get(port, route, timeout=4)
    ledger = raw["stats"]
    if account_key and (raw.get("selected_key") != account_key or ledger.get("account_key") != account_key):
        raise ValueError("MaaPetit returned a different ledger")
    if ledger.get("scope") != "fishing_stats" or not ledger.get("days"):
        raise ValueError("Fishing ledger unavailable")
    report = summarize(raw, read_prices(root) if root else None)
    if not report["days"]:
        raise ValueError("No valid records in fishing ledger")
    return report


def ledger_versions(root):
    folder = root / "config" / "fishing_stats"
    versions = []
    for entry in folder.rglob("*.json"):
        try:
            info = entry.stat()
        except FileNotFoundError:
            continue
        versions.append((entry.relative_to(folder), info.st_mtime_ns, info.st_size))
    return sorted(versions)


class AccountSource(MaaPetitSource):
    def __init__(self, config):
        super().__init__(Path(config["maa_root"]), config["maa_port"])
        self.account_key = config.get("account_key")
        self.report_failed = False

    def sample(self):
        logs = self.log_snapshot()
        if logs is None:
            self.versions = None
            return {"online": False, "running": None, "logs": None}
        running = None
        try:
            instances = native_get(self.port, "maa/state")["instances"]
            running = any(row.get("is_running") for row in instances.values())
        except (AttributeError, OSError, http.client.HTTPException, ValueError, KeyError):
            pass
        now = time.monotonic()
        try:
            versions = ledger_versions(self.root)
            if versions != self.versions or now - self.report_checked >= HEARTBEAT_SECONDS:
                self.report = read_report(self.port, self.account_key, self.root)
                self.versions = versions
                self.report_checked = now
                if self.report_failed:
                    logging.info("Fishing report recovered")
                self.report_failed = False
        except (AttributeError, OSError, http.client.HTTPException, TypeError, ValueError, KeyError) as error:
            # Preserve the remote report when the app is writing a file or changing accounts.
            if not self.report_failed:
                logging.warning("Fishing report unavailable (%s), keeping previous report", type(error).__name__)
            self.report_failed = True
            self.report = None
            self.versions = None
        return {"online": True, "running": running, "logs": display_logs(logs)}


class DirectHTTPS(http.client.HTTPSConnection):
    """Connect via the physical adapter while verifying TLS against the original hostname."""

    def __init__(self, host, address, source, timeout):
        super().__init__(host, timeout=timeout, source_address=(source, 0) if source else None)
        self.address = address

    def connect(self):
        stream = socket.create_connection((self.address, self.port), self.timeout, self.source_address)
        try:
            self.sock = self._context.wrap_socket(stream, server_hostname=self.host)
        except Exception:
            stream.close()
            raise


def direct_routes(host):
    # Only query the public hostname. The upload token is used exclusively on the dashboard connection.
    if host not in DIRECT_HOSTS:
        return []
    from win32com.client import GetObject

    wmi = GetObject("winmgmts:root/cimv2")
    physical = {a.InterfaceIndex for a in wmi.ExecQuery(
        "SELECT InterfaceIndex FROM Win32_NetworkAdapter WHERE PhysicalAdapter = True AND NetEnabled = True"
    )}
    adapters = wmi.ExecQuery(
        "SELECT IPAddress, DefaultIPGateway, InterfaceIndex FROM Win32_NetworkAdapterConfiguration WHERE IPEnabled = True"
    )
    sources = [ip for a in adapters if a.InterfaceIndex in physical and a.DefaultIPGateway
               for ip in (a.IPAddress or ()) if ":" not in ip]
    if not sources:
        return []
    resolver = DirectHTTPS("dns.alidns.com", "223.5.5.5", sources[0], timeout=4)
    try:
        resolver.request("GET", f"/resolve?name={host}&type=A", headers={"Accept": "application/dns-json"})
        with resolver.getresponse() as response:
            if response.status != 200:
                return []
            answers = json.load(response).get("Answer", [])
    finally:
        resolver.close()
    return [(sources[0], row["data"]) for row in answers
            if row.get("type") == 1 and ipaddress.IPv4Address(row["data"]).is_global]


def first_verified(candidates, stagger=.3):
    """Race only the TLS handshakes. Late connections never receive a payload."""
    ready = threading.Event()
    lock = threading.Lock()
    picked = []
    errors = []

    def dial(index, candidate):
        try:
            if not ready.wait(stagger * index):
                candidate.connect()
                with lock:
                    if not ready.is_set():
                        picked.append(candidate)
                        ready.set()
                        return
        except Exception as exc:
            with lock:
                errors.append(exc)
                if len(errors) == len(candidates):
                    ready.set()
        candidate.close()

    executor = ThreadPoolExecutor(max_workers=len(candidates),thread_name_prefix="dashboard-tls")
    try:
        for index, candidate in enumerate(candidates):
            executor.submit(dial,index,candidate)
        ready.wait(12)
        with lock:
            ready.set()
            if picked:
                return picked[0]
            if len(errors) == len(candidates):
                raise errors[-1]
            raise TimeoutError("HTTPS connection deadline exceeded")
    finally:
        executor.shutdown(wait=False)


class DashboardConnection:
    def __init__(self, site, token):
        target = urlsplit(site)
        if target.scheme == "https":
            connection = http.client.HTTPSConnection
        elif target.scheme == "http" and target.hostname == "127.0.0.1":
            connection = http.client.HTTPConnection
        else:
            raise ValueError("HTTPS is required for remote synchronization")
        self.host, self.port = target.hostname, target.port
        self.connection = connection
        self.client = None
        self.compression = False
        self.allow_direct = target.hostname in DIRECT_HOSTS and target.scheme == "https" and target.port in (443, None)
        self.routes = []
        self.refresh_routes_at = 0
        self.path = target.path.rstrip("/") + "/api/sync"
        self.headers = {
            "Authorization": "Bearer " + token,
            "Content-Type": "application/json",
            "User-Agent": "MaaPetit-Fishing-Dashboard/1.0",
        }

    def reconnect(self):
        if self.client is not None:
            self.client.close()
            self.client = None

    def connect(self, fallback=False):
        primary = self.connection(self.host, self.port, timeout=8)
        if not self.allow_direct:
            return primary
        now = time.monotonic()
        if now >= self.refresh_routes_at:
            self.routes = []
            try:
                ips = list(dict.fromkeys(a[4][0] for a in socket.getaddrinfo(
                    self.host,443,type=socket.SOCK_STREAM) if ipaddress.ip_address(a[4][0]).is_global))
                if len(ips)>1:
                    self.routes = [(None,ip) for ip in ips[1:3]]
                    self.refresh_routes_at = now + 40
                elif fallback:
                    self.refresh_routes_at = now + 60
                    self.routes = direct_routes(self.host)[:2]
            except Exception as error:
                logging.info("Direct route unavailable (%s)", type(error).__name__)
        if not self.routes:
            return primary
        return first_verified([primary, *(DirectHTTPS(self.host, address, source, timeout=8)
                               for source,address in self.routes)])

    def send(self, payload):
        raw = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode()
        # The endpoint replaces the snapshot atomically, so a lost acknowledgement is safe to retry.
        for attempt in range(2):
            try:
                if self.client is None or self.client.sock is None:
                    self.client = self.connect(fallback=attempt>0)
                headers = self.headers.copy()
                body = raw
                if self.compression and len(raw) >= 4096:
                    compressed = gzip.compress(raw, compresslevel=3, mtime=0)
                    if len(compressed) < len(raw):
                        headers["Content-Encoding"]="gzip"
                        body=compressed
                self.client.request("POST", self.path, body, headers)
                with self.client.getresponse() as response:
                    data = response.read()
                    status = response.status
                    if status == 200 and response.headers.get_content_type() == "application/json":
                        reply = json.loads(data)
                        self.compression = reply.get("acceptGzip") is True
                        return reply["reportVersion"]
            except (OSError, http.client.HTTPException):
                self.reconnect()
                if attempt:
                    raise
            else:
                if status in (400,415) and "Content-Encoding" in headers and not attempt:
                    self.compression = False
                    self.reconnect()
                    continue
                if status not in (408, 500, 502, 503, 504, 520, 521, 522, 523, 524):
                    self.client.close()
                    raise RuntimeError(f"Sync endpoint returned HTTP {status}")
                self.reconnect()
                if attempt:
                    raise RuntimeError(f"Sync endpoint returned HTTP {status}")
            time.sleep(0.35)


class LedgerWake:
    """Wake the scheduled collector on changes to MaaPetit's ledger directory."""
    def __init__(self, root):
        self.folder = root / "config" / "fishing_stats"
        self.handle = None

    def close(self):
        if self.handle is not None:
            try:
                import win32file
                win32file.FindCloseChangeNotification(self.handle)
            except Exception:
                pass
            self.handle = None

    def wait(self, delay):
        if delay <= 0:
            return False
        try:
            import win32con
            import win32event
            import win32file
            if self.handle is None:
                flags = (win32con.FILE_NOTIFY_CHANGE_LAST_WRITE | win32con.FILE_NOTIFY_CHANGE_SIZE |
                         win32con.FILE_NOTIFY_CHANGE_FILE_NAME | win32con.FILE_NOTIFY_CHANGE_DIR_NAME)
                self.handle = win32file.FindFirstChangeNotification(str(self.folder), True, flags)
            if win32event.WaitForSingleObject(self.handle, int(delay * 1000)) == win32event.WAIT_OBJECT_0:
                win32file.FindNextChangeNotification(self.handle)
                # Coalesce the temporary file and its atomic replacement.
                time.sleep(.08)
                return True
        except Exception:
            # Missing directories and shares without change support remain usable.
            self.close()
            time.sleep(delay)
        return False


def synchronize(config):
    source = AccountSource(config)
    dashboard = DashboardConnection(config["site"], config["publisher_token"])
    wake = LedgerWake(source.root)
    previous = None
    published = None
    sent_at = 0
    failures = 0
    while True:
        started = time.monotonic()
        try:
            sample = source.sample()
            report = source.report
            changed = report is not None and report["version"] != published
            if changed or sample != previous or started - sent_at >= HEARTBEAT_SECONDS or failures:
                payload = sample.copy()
                if changed:
                    payload["report"] = report
                published = dashboard.send(payload)
                if changed and published != report["version"]:
                    raise ValueError("Unconfirmed report version")
                if previous is None or failures:
                    logging.info("Synchronization confirmed (MaaPetit online: %s, report: %s)",
                                 sample["online"], bool(published))
                previous = sample
                sent_at = time.monotonic()
                failures = 0
        except (OSError, http.client.HTTPException, ValueError, TypeError, KeyError, RuntimeError) as error:
            failures += 1
            if failures in (1, 10) or failures % 60 == 0:
                reason = str(error) if isinstance(error, RuntimeError) else type(error).__name__
                logging.warning("Synchronization failed (%s)", reason)
        delay = max(0, POLL_SECONDS - (time.monotonic() - started))
        if failures:
            time.sleep(min(6, failures * .75))
        elif wake.wait(delay):
            source.versions = None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--state", type=Path, required=True)
    state = parser.parse_args().state
    with (state / "sync-worker.lock").open("a+b") as lock:
        lock.seek(0)
        try:
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        except OSError:
            return
        log = RotatingFileHandler(state / "publisher.log", maxBytes=256000, backupCount=2, encoding="utf-8")
        logging.basicConfig(handlers=[log], level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
        config = json.loads((state / "publisher.json").read_text(encoding="utf-8-sig"))
        logging.info("Account sync started (account selected: %s)", bool(config.get("account_key")))
        synchronize(config)


if __name__ == "__main__":
    main()
