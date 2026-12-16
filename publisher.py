"""Read the local MaaPetit APIs and publish only fishing data and display logs."""

import argparse
from datetime import datetime
import hashlib
import json
import logging
import re
import time
from logging.handlers import RotatingFileHandler
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener


from fishing_report import (CHINA_TZ, COUNTS, POND_FIELDS, POND_MODE, RARITY_ORDER,
                            aggregate_day, catch_calendar, day_insights)


DATE = re.compile(r"\d{4}-\d{2}-\d{2}\Z")
LOG_TYPES = {"info", "success", "error", "warning", "debug", "focus", "agent", "system"}
SENSITIVE_LABEL = re.compile(
    r"(?i)(?:api[ _-]?key|authorization|cookie|bearer|password|secret|token|webhook|\bcdk\b|凭据|密钥|口令|密码|令牌)\s*(?:[=：:]|\s+bearer)",
)
REDACTIONS = (
    (re.compile(r"(?i)\b[a-z][a-z0-9+.-]{1,15}://[^\s<>'\"，。；）\])]+"), "[链接]"),
    (re.compile(r"(?i)(?<![\w.])(?:[a-z]:[\\/]|\\\\)[^\r\n<>\"|，。；）]+"), "[本机路径]"),
    (re.compile(r"(?i)(?:/(?:home|users|opt|tmp|private|var|mnt|etc)/)[^\s<>\"，。；）]+"), "[本机路径]"),
    (re.compile(r"(?i)\b[\w.+-]+@[\w.-]+\.[a-z]{2,}\b"), "[邮箱]"),
    (re.compile(r"\b(?:[0-9]{1,3}\.){3}[0-9]{1,3}\b"), "[IP]"),
    (re.compile(r"(?i)\b(?:[a-f0-9]{1,4}:){3,}[a-f0-9:]+\b"), "[IP]"),
    (re.compile(r"(?<!\d)\d{7,}(?!\d)"), "[编号]"),
    (re.compile(r"(?i)\b[A-Z0-9_-]{32,}\b"), "[标识]"),
)


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


LOCAL_HTTP = build_opener(ProxyHandler({}), NoRedirect())
UPLOAD_HTTP = build_opener(ProxyHandler({}), NoRedirect())


def read_json(opener, request, timeout):
    with opener.open(request, timeout=timeout) as response:
        if response.headers.get_content_type() != "application/json":
            raise ValueError("unexpected media type")
        return json.load(response)


def native_get(port, route, timeout=1.2):
    result = read_json(LOCAL_HTTP, f"http://127.0.0.1:{port}/api/{route}", timeout)
    if not isinstance(result, dict):
        raise ValueError("unexpected MaaPetit response")
    return result


def clean_text(value, limit):
    if not isinstance(value, str):
        return ""
    for pattern, replacement in REDACTIONS:
        value = pattern.sub(replacement, value)
    return value.strip()[:limit]


def count(value):
    return value if type(value) is int and 0 <= value < 2**53 else 0


def values(source, prefix=""):
    result = {key: count(source.get(prefix + key)) for key in COUNTS}
    if prefix:
        result["active_days"] = count(source.get("active_days"))
    return result


def text_map(source, allowed):
    return {name: value for name, value in source.items() if value in allowed}


def session_calendar_day(session, fallback_day):
    raw = session.get("started_at")
    if isinstance(raw, str) and raw:
        try:
            parsed = datetime.fromisoformat(raw.replace("Z", "+00:00"))
            if parsed.tzinfo is not None:
                parsed = parsed.astimezone(CHINA_TZ)
            return parsed.date().isoformat()
        except ValueError:
            if len(raw) >= 10 and DATE.fullmatch(raw[:10]):
                return raw[:10]
    return fallback_day


def build_fish_list(fish_map, rarity_map, radiant_map):
    rarities = text_map(rarity_map or {}, {"blue", "purple", "gold", "radiant"})
    radiants = radiant_map or {}
    names = set((fish_map or {}).keys()) | set(radiants.keys())
    items = []
    for name in names:
        total = count((fish_map or {}).get(name))
        rad = count(radiants.get(name))
        if total <= 0 and rad <= 0:
            continue
        items.append({
            "name": clean_text(name, 60),
            "count": max(total, rad),
            "rarity": rarities.get(name),
            "radiant": rad,
        })
    items.sort(key=lambda item: (-item["radiant"], -item["count"], item["name"]))
    return items


def session_details(session):
    meta = session.get("meta") or {}
    details = {}
    if session.get("mode") == POND_MODE:
        for field, choices in POND_FIELDS.items():
            if meta.get(field) in choices:
                details[field] = meta[field]
    for key in ("turnarounds", "pier_bypasses", "no_catch_stop_minutes"):
        if type(meta.get(key)) is int:
            details[key] = count(meta[key])
    if meta.get("cast_strategy") in ("classic", "center_recheck"):
        details["cast_strategy"] = meta["cast_strategy"]
    if type(session.get("eats")) is int:
        details["eats"] = count(session["eats"])
    reason = session.get("stop_reason")
    if isinstance(reason, str) and reason:
        if re.fullmatch(r"连续\s*\d+\s*分钟未有鱼获", reason):
            details["stopReason"] = reason
        else:
            known = ("手动停止", "切换账号", "背包已满", "食物耗尽", "失焦", "超时", "断线", "达到目标", "丢失白线", "到达终点")
            details["stopReason"] = next((value for value in known if value in reason), "任务已结束")
    latest = session.get("last_catch") or {}
    if latest.get("time"):
        details["lastCatch"] = {
            "time": latest["time"], "name": clean_text(latest.get("name"), 60),
            "cast": count(latest.get("cast_no")), "radiant": bool(latest.get("radiant")),
            "rarity": latest.get("rarity") if latest.get("rarity") in RARITY_ORDER else "normal",
        }
    hours = {}
    for hour, item in (session.get("hourly") or {}).items():
        if hour.isdecimal() and 0 <= int(hour) < 24 and isinstance(item, dict):
            hours[str(int(hour))] = [count(item.get("catches")), count(item.get("active_secs"))]
    if hours:
        details["hours"] = hours
    return details


def session_ref(session, day, index):
    # New 33-character inland_lake IDs all redact to the same string. Hash
    # the original locally so distinct sessions cannot collapse to one row.
    source = str(session.get("id") or "").strip() or str(session.get("session_id") or "").strip()
    ref = source or f"{day}-{index}"
    return "s-" + hashlib.sha256(("maapetit-session-v1:" + ref).encode("utf-8")).hexdigest()[:24]


def summarize(raw, prices=None):
    ledger = raw["stats"]
    sessions_by_day = {}
    seen_ids = set()
    legacy_days = {}

    for raw_day, data in ledger["days"].items():
        if not DATE.fullmatch(raw_day):
            continue
        raw_sessions = data.get("sessions")
        if not raw_sessions:
            summary = data.get("summary", {})
            legacy_days[raw_day] = {
                "summary": values(summary),
                "fish": build_fish_list(data.get("fish", {}), data.get("fish_rarity", {}), data.get("radiant_fish", {})),
                "modes": {clean_text(mode, 32): values(row) for mode, row in summary.get("by_mode", {}).items()},
                "sessions": [],
            }
            continue

        for idx, session in enumerate(raw_sessions):
            sid = session_ref(session, raw_day, idx)
            if sid in seen_ids:
                continue
            seen_ids.add(sid)
            cal_day = session_calendar_day(session, raw_day)
            if not DATE.fullmatch(cal_day):
                continue
            cleaned_session = {
                "id": sid,
                "startedAt": session.get("started_at"),
                "endedAt": session.get("ended_at") or session.get("updated_at"),
                "mode": clean_text(session.get("mode"), 32),
                "status": clean_text(session.get("status"), 32),
                **values(session),
                **session_details(session),
                "fish": build_fish_list(
                    session.get("fish") or {},
                    session.get("fish_rarity") or {},
                    session.get("radiant_fish") or {},
                ),
            }
            sessions_by_day.setdefault(cal_day, []).append(cleaned_session)

    days = dict(legacy_days)
    for cal_day, day_sessions in sessions_by_day.items():
        days[cal_day] = aggregate_day(day_sessions)

    totals = dict.fromkeys(COUNTS, 0)
    for day_data in days.values():
        day_summary = day_data["summary"]
        for field in COUNTS:
            totals[field] += day_summary.get(field, 0)
    totals["active_days"] = len(days)

    price_lookup = {}
    if prices:
        aliases = {"赤红": "赤魟", "赤钉": "赤魟", "赤杠": "赤魟", "赤缸": "赤魟",
                   "彩石鳑皱": "彩石鳑鲏", "彩石旁鲏": "彩石鳑鲏", "彩石螃鲏": "彩石鳑鲏", "彩石鎊鲏": "彩石鳑鲏",
                   "黄金突额隆头鱼": "金黄突额隆头鱼", "云果的草鱼": "草鱼", "松球鱼": "松毬鱼",
                   "红杉鱼": "红衫鱼", "翻车豚": "翻车鲀", "虎河豚": "虎河鲀"}
        simplified = str.maketrans("魚鮭鯧銀紅皺黃藍龍帶雲紋", "鱼鲑鲳银红皱黄蓝龙带云纹")
        for name in {fish["name"] for day in days.values() for fish in day["fish"]}:
            normalized = name if name in prices else name.translate(simplified)
            canonical = aliases.get(normalized, normalized)
            if canonical in prices:
                price_lookup[name] = {**prices[canonical], "name": canonical}
    report = {
        "updatedAt": ledger.get("updated_at"), "totals": totals, "days": days,
        "insights": {"prices": price_lookup, "dates": {k: day_insights(v, price_lookup) for k, v in days.items()},
                     "calendar": catch_calendar(days)},
    }
    serialized = json.dumps(report, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
    report["version"] = hashlib.sha256(serialized.encode()).hexdigest()
    return report


# The log API is process-wide. Keep these rules aligned with the Windows Dart
# collector so unrelated tasks and identifiers stay off the network.
FISHING_EVENT = re.compile(
    r"钓鱼|垂钓|渔获|鱼获|鱼竿|鱼群|鱼影|鱼饵|钓具|钓点|钓获|上鱼|跑鱼|抛竿|提竿|收竿|咬钩|脱钩|收线|控线|海岸巡逻|海岸尽头|鱼塘|河钓|白线巡塘|第\s*\d+\s*竿")
PRIVATE_EVENT = re.compile(
    r"[\r\n]|账号|帐号|账户|用户|昵称|好友|聊天|登录|密码|口令|凭据|秘钥|密钥|令牌|验证码|手机|邮箱|设备名|电脑名|路径|配置文件|截图|做菜|烹饪|捕虫|赶海|\b(?:uid|openid|token|cookie|secret|password|authorization)\b", re.I)
LOG_TIME = re.compile(r"(?:\d{4}-\d\d-\d\d[T ])?\d\d:\d\d:\d\d(?:\.\d{1,9})?(?:Z|[+-]\d\d:?\d\d)?")


def fishing_event(message):
    if not isinstance(message, str) or len(message) > 4096 or SENSITIVE_LABEL.search(message):
        return ""
    if message.startswith("常驻辅助已启动") and "自动提竿" in message:
        return "常驻辅助已启动（自动提竿）"
    if PRIVATE_EVENT.search(message) or not FISHING_EVENT.search(message):
        return ""
    return clean_text(message, 650)


def display_logs(instances):
    rows = []
    for index, (name, entries) in enumerate(sorted(instances.items()), start=1):
        source = "常驻辅助" if name == "maapetit-exploration" else f"运行实例 {index}"
        for item in entries[-300:]:
            message = fishing_event(item.get("message"))
            timestamp = item.get("timestamp")
            if not message or not isinstance(timestamp, str) or not LOG_TIME.fullmatch(timestamp):
                continue
            level = item.get("type")
            rows.append({"time": timestamp[:40], "source": source,
                         "level": level if level in LOG_TYPES else "info", "text": message})
    rows.sort(key=lambda row: row["time"])
    return rows[-300:]


def file_versions(root):
    values = []
    for entry in (root / "config" / "fishing_stats").glob("*.json"):
        try:
            stat = entry.stat()
            values.append((entry.name, stat.st_mtime_ns, stat.st_size))
        except FileNotFoundError:
            continue
    return sorted(values)


class MaaPetitSource:
    def __init__(self, root, port):
        self.root = root
        self.port = port
        self.report = None
        self.versions = None
        self.report_checked = 0

    def log_snapshot(self):
        try:
            return native_get(self.port, "logs")
        except (OSError, URLError, ValueError):
            pass
        try:
            config = json.loads((self.root / "config" / "mxu-MaaPetit.json").read_text(encoding="utf-8-sig"))
            start = int(config.get("settings", {}).get("webServerPort", 12701))
        except (OSError, TypeError, ValueError):
            start = 12701
        for port in range(max(1, start), min(65536, start + 8)):
            if port == self.port:
                continue
            try:
                if native_get(port, "heartbeat", timeout=0.25).get("ok") is True:
                    ledger = native_get(port, "fishing-stats")
                    if ledger.get("stats", {}).get("scope") == "fishing_stats":
                        self.port = port
                        self.report_checked = 0
                        return native_get(port, "logs")
            except (OSError, URLError, ValueError):
                continue
        return None

    def sample(self):
        logs = self.log_snapshot()
        if logs is None:
            return {"online": False, "running": None, "logs": None}
        running = None
        try:
            instances = native_get(self.port, "maa/state")["instances"]
            running = any(row.get("is_running") for row in instances.values())
        except (AttributeError, OSError, URLError, ValueError, KeyError):
            pass
        now = time.monotonic()
        versions = file_versions(self.root)
        if versions != self.versions or now - self.report_checked >= 45:
            try:
                self.report = summarize(native_get(self.port, "fishing-stats"))
                self.versions = versions
                self.report_checked = now
            except (OSError, URLError, ValueError, KeyError):
                pass
        return {"online": True, "running": running, "logs": display_logs(logs)}


def upload(url, token, payload):
    encoded = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode()
    request = Request(url, method="POST", data=encoded,
                      headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json",
                               "User-Agent": "MaaPetit-Fishing-Dashboard/1.0"})
    return read_json(UPLOAD_HTTP, request, timeout=12)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--state", required=True, type=Path)
    args = parser.parse_args()
    log = RotatingFileHandler(args.state / "publisher.log", maxBytes=256000, backupCount=2, encoding="utf-8")
    logging.basicConfig(handlers=[log], level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    logging.info("Synchronization worker started")
    config = json.loads((args.state / "publisher.json").read_text(encoding="utf-8-sig"))
    base = config["site"].rstrip("/")
    target = urlsplit(base)
    if target.scheme != "https" and not (target.scheme == "http" and target.hostname == "127.0.0.1"):
        raise ValueError("HTTPS is required for a remote upload")
    source = MaaPetitSource(Path(config["maa_root"]), config["maa_port"])
    last_sent, last_payload, published = -99, None, None
    failures = 0
    while True:
        try:
            payload = source.sample()
            report = source.report
            if report is not None and report["version"] != published:
                payload["report"] = report
            if payload != last_payload or time.monotonic() - last_sent >= 12:
                result = upload(base + "/api/sync", config["publisher_token"], payload)
                if last_payload is None:
                    logging.info("First synchronization completed (MaaPetit online: %s)", payload["online"])
                published = result["reportVersion"]
                last_payload = {key: value for key, value in payload.items() if key != "report"}
                last_sent = time.monotonic()
                if failures:
                    logging.info("Synchronization recovered")
                failures = 0
        except (OSError, URLError, ValueError, TypeError, KeyError) as error:
            failures += 1
            if failures in (1, 10) or failures % 60 == 0:
                detail = f" HTTP {error.code}" if isinstance(error, HTTPError) else ""
                logging.warning("Synchronization failed (%s%s)", type(error).__name__, detail)
        time.sleep(min(30, 2.5 + failures * 2))


if __name__ == "__main__":
    main()
