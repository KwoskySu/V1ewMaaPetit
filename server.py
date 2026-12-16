"""Petit Planet dashboard: isolated spaces, role-scoped credentials and real-time reports."""

import argparse
import hmac
import hashlib
import gzip
import os
from ipaddress import ip_address
import json
import re
import secrets
import sqlite3
import threading
import time
import zlib
from contextlib import ExitStack, closing, contextmanager
from datetime import date, datetime, timedelta, timezone
from http.cookies import CookieError, SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from dashboard_keys import (ADMIN_AGE, VIEW_AGE, DEFAULT, Access, Problem, admin_keys, database, expired,
                            initialize, load_config, now_ms, public_key, sha, string_field, usable)
from fishing_report import (COUNTS, MODE_COUNTS, POND_MODE, RARITY_ORDER, catch_calendar,
                            day_insights, pond_day)


SOURCE_REPO = "https://github.com/KwoskySu/V1ewMaaPetit"
LOCAL_HOSTS = frozenset(("localhost", "127.0.0.1", "::1"))
BASE = "/fishing/"
COOKIE = "vmp_session"
ADMIN_COOKIE = "vmp_admin_session"
TRIAL_COOKIE = "vmp_trial_device"
SESSION_SECONDS = VIEW_AGE
ALL_DAYS = "all"
RECENT_WEEK = "week"
WEEK_DAY_COUNT = 7
RECENT_SESSIONS_LIMIT = 200
DAY_PATTERN = re.compile(r"\d{4}-\d{2}-\d{2}\Z")
CHINA_TZ = timezone(timedelta(hours=8))
WEB = Path(__file__).parent / "web"
ASSETS = {
    "home.html": "text/html; charset=utf-8",
    "downloads.html": "text/html; charset=utf-8",
    "downloads.js": "text/javascript; charset=utf-8",
    "home.css": "text/css; charset=utf-8",
    "common.js": "text/javascript; charset=utf-8",
    "home.js": "text/javascript; charset=utf-8",
    "admin.html": "text/html; charset=utf-8",
    "admin-login.html": "text/html; charset=utf-8",
    "admin.js": "text/javascript; charset=utf-8",
    "spaces.css": "text/css; charset=utf-8",
    "spaces.js": "text/javascript; charset=utf-8",
    "site.css": "text/css; charset=utf-8",
    "site.js": "text/javascript; charset=utf-8",
    "favicon.ico": "image/x-icon",
    "apple-touch-icon.png": "image/png",
    "starry.webp": "image/webp",
    "meadow.webp": "image/webp",
    "planet.webp": "image/webp",
    "field-guide.webp": "image/webp",
    "viewmaapetit.png": "image/png",
    "rod.webp": "image/webp",
}


# Public artifacts are allowlisted separately from the dashboard and all state files.
PACKAGES = {
    "V1ewMaaPetit.exe": ("windows", "application/octet-stream", "desktop-app"),
    "V1ewMaaPetit.apk": ("android", "application/vnd.android.package-archive", "mobile-app"),
}

MIN_WINDOWS = "2.2.7"
APP_AGENT = re.compile(r"V1ewMaaPetit/([0-9]{1,6}\.[0-9]{1,6}(?:\.[0-9]{1,6})?)\Z")
CLIENT_VERSIONS = {
    "windows": ("2.2.7", 18, "查看 MaaPetit 渔获、鱼塘河钓和实时日志。支持本机账本采集、断线自动重连和按空间隔离数据。"),
    "android": ("2.2.6", 17, "未钓鱼时显示「待机中」。钓鱼完成与手动停止、任务中断分别提醒，支持多账号和通知栏设置。可在应用内下载并覆盖安装，保留原设置。"),
}


LEGACY_PACKAGES = {"PetitFishing.exe": "V1ewMaaPetit.exe", "PetitFishing-debug.apk": "V1ewMaaPetit.apk"}
PART_BYTES = 512 * 1024
PART_ROUTE = re.compile(r"downloads/parts/([a-f0-9]{64})/(0|[1-9][0-9]{0,4})\.bin\Z")


# SuAutoFish is an independent download. It must never be offered as a
# V1ewMaaPetit client update or change the Android and Windows version gates.
SUAF_INSTALLER = "SuAutoFish-0.1.4.exe"
SUAF_DOWNLOADS = (SUAF_INSTALLER, "SuAutoFish-0.1.3.exe")


def suaf_download(directory, name=SUAF_INSTALLER):
    if name not in SUAF_DOWNLOADS:
        return None
    path = directory / name
    if not path.is_file() or path.is_symlink() or path.stat().st_size == 0:
        return None
    digest = hashlib.sha256()
    with path.open("rb") as contents:
        for buf in iter(lambda: contents.read(1024 * 1024), b""):
            digest.update(buf)
    return path, {"sha256": digest.hexdigest(), "bytes": path.stat().st_size}


def package_catalog(root, directory=None):
    """Read the installed bundle or the matching development outputs once per startup."""
    files = {}
    for name, (platform, content_type, project) in PACKAGES.items():
        path = (directory or root / "downloads") / name
        if directory is None and not path.is_file():
            path = root / project / "dist" / name
        if not path.is_file() or path.is_symlink() or not path.stat().st_size:
            continue
        digest = hashlib.sha256()
        parts = []
        with path.open("rb") as stream:
            for block in iter(lambda: stream.read(PART_BYTES), b""):
                digest.update(block)
                parts.append(hashlib.sha256(block).hexdigest())
        version, build, notes = CLIENT_VERSIONS[platform]
        files[name] = (path, {"version": version, "build": build, "releaseNotes": notes,
                              **({"minimumVersion": MIN_WINDOWS, "mandatory": True} if platform=="windows" else {}),
                              "platform": platform, "filename": name, "bytes": path.stat().st_size,
                              "sha256": digest.hexdigest(), "url": BASE + "downloads/" + name,
                              "_parts": parts})
    return files


def byte_range(header, size):
    if not header:
        return 0, size - 1
    match = re.fullmatch(r"bytes=([0-9]{0,18})-([0-9]{0,18})", header.strip())
    if not match or not any(match.groups()):
        return None
    a, b = match.groups()
    if not a:
        start, end = max(0, size - int(b)), size - 1
    else:
        start, end = int(a), min(size - 1, int(b)) if b else size - 1
    return (start, end) if start <= end and start < size else None


def encode_json(data):
    return json.dumps(data, ensure_ascii=False, separators=(",", ":"))


def decode_upload(raw, encoding, limit=16 * 1024 * 1024):
    """Bound decompressed data too. Only accept a single complete gzip member."""
    if encoding in ("", "identity"):
        return raw
    if encoding != "gzip":
        raise Problem(415, "unsupported_encoding")
    try:
        decoder = zlib.decompressobj(16 + zlib.MAX_WBITS)
        decoded = decoder.decompress(raw, limit + 1)
    except zlib.error as error:
        raise Problem(400, "invalid_compression") from error
    if len(decoded) > limit or decoder.unconsumed_tail:
        raise Problem(413, "body_too_large")
    if not decoder.eof or decoder.unused_data:
        raise Problem(400, "invalid_compression")
    return decoded


def calendar_day(beijing_now=None):
    now = beijing_now or datetime.now(CHINA_TZ)
    return now.date().isoformat()


@contextmanager
def transaction(path, write=False):
    if isinstance(path, sqlite3.Connection):
        yield path
    else:
        with closing(database(path)) as db, db:
            db.execute("BEGIN IMMEDIATE" if write else "BEGIN")
            yield db


FISHING_MODES = frozenset(("fixed", "coastal", "bazaar", "bazaar_bridge", POND_MODE))
FINISHED_STATES = frozenset(("completed", "stopped", "cancelled", "aborted", "interrupted", "failed"))


def active_fishing(task, running):
    # The MaaPetit state flag covers every task, including unrelated helpers.
    # A helper can outlive a fishing run by hours.
    return bool(running and task.get("mode") in FISHING_MODES and task.get("status") == "running")


def recent_sessions(db, key_id):
    for row in db.execute("SELECT data FROM report_days WHERE key_id=? ORDER BY day DESC", (key_id,)):
        sessions = json.loads(row["data"]).get("sessions") or []
        if sessions:
            return sessions
    return []


def task_ref(task):
    if not task or not (task.get("id") or task.get("startedAt")):
        return None
    return sha(encode_json([task.get("mode"), task.get("startedAt"), task.get("id")]))[:24]


def finished_task(sessions):
    # Also report the previous finish when another run has already started.
    # This keeps short gaps between two runs visible to a polling phone.
    for task in sessions:
        if task.get("mode") in FISHING_MODES and task.get("status") in FINISHED_STATES:
            return {"id": task_ref(task), "mode": task.get("mode"), "status": task["status"],
                    "startedAt": task.get("startedAt"), "endedAt": task.get("endedAt"),
                    "catches": task.get("catches"), "durationSecs": task.get("duration_secs"),
                    "reason": task.get("stopReason")}
    return None


def store_upload(path, payload, key_id=DEFAULT):
    report = payload.get("report")
    logs = payload.get("logs")
    if type(payload.get("online")) is not bool or type(payload.get("running")) not in (bool, type(None)):
        raise ValueError("invalid source status")
    if logs is not None and (not isinstance(logs, list) or len(logs) > 300 or any(
            not isinstance(row, dict) or not isinstance(row.get("text"), str) for row in logs)):
        raise ValueError("invalid logs")
    device = payload.get("deviceName", payload.get("device_name", ""))
    if not isinstance(device, str) or len(device) > 128:
        raise ValueError("invalid device name")
    if report is not None:
        days = report["days"]
        if not isinstance(days, dict) or len(days) > 400 or not all(DAY_PATTERN.fullmatch(d) for d in days):
            raise ValueError("invalid report days")
        if not isinstance(report["version"], str) or not 1 <= len(report["version"]) <= 256:
            raise ValueError("invalid report version")
        if not isinstance(report["totals"], dict) or not isinstance(report.get("insights", {}), dict):
            raise ValueError("invalid summary")
        for day, data in days.items():
            date.fromisoformat(day)
            if not isinstance(data["summary"]["catches"], int) or not isinstance(data.get("sessions", []), list):
                raise ValueError("invalid daily summary")
    with transaction(path, True) as db:
        if report is not None:
            db.executemany("""
                INSERT INTO report_days(key_id,day,catches,data) VALUES (?, ?, ?, ?)
                ON CONFLICT(key_id,day) DO UPDATE SET catches = excluded.catches, data = excluded.data
                WHERE report_days.data <> excluded.data
            """, [(key_id, day, value["summary"]["catches"], encode_json(value)) for day, value in days.items()])
            if days:
                placeholders = ",".join("?" for _ in days)
                db.execute(f"DELETE FROM report_days WHERE key_id=? AND day NOT IN ({placeholders})",
                           (key_id, *days))
            else:
                db.execute("DELETE FROM report_days WHERE key_id=?", (key_id,))
            db.execute("REPLACE INTO report VALUES (?,1,?,?,?)", (
                key_id, report["version"], report.get("updatedAt"), encode_json(report["totals"])))
            db.execute("REPLACE INTO report_details VALUES (?,1,?)",
                       (key_id, encode_json(report.get("insights", {}))))
        now = now_ms()
        log_data = encode_json(logs) if logs is not None else None
        running = payload.get("running")
        if running:
            if report is not None:
                sessions = next((days[d]["sessions"] for d in sorted(days,reverse=True)
                                 if days[d].get("sessions")), [])
            else:
                sessions = recent_sessions(db, key_id)
            running = bool(payload["online"] and sessions and active_fishing(sessions[0], running))
        db.execute("""
            INSERT INTO live VALUES (?,1,?,?,?,COALESCE(?,'[]'))
            ON CONFLICT(key_id,id) DO UPDATE SET synced_at=excluded.synced_at, online=excluded.online,
                running=excluded.running,logs=COALESCE(?,live.logs)
        """, (key_id, now, payload["online"], running, log_data, log_data))
        db.execute("""UPDATE access_keys SET last_sync_at=?, last_seen_at=?,
            device_name=COALESCE(NULLIF(?,''),device_name) WHERE key_id=?""", (now, now, device.strip(), key_id))
        report_row = db.execute("SELECT version,totals FROM report WHERE key_id=?", (key_id,)).fetchone()
        if report_row and payload["online"]:
            total = json.loads(report_row["totals"]).get("catches", 0)
            previous = db.execute("SELECT stamp,catches FROM catch_samples WHERE key_id=? ORDER BY stamp DESC LIMIT 1",
                                  (key_id,)).fetchone()
            if previous and (now - previous["stamp"] > 45000 or previous["catches"] > total):
                db.execute("DELETE FROM catch_samples WHERE key_id=?", (key_id,))
            db.execute("DELETE FROM catch_samples WHERE key_id=? AND stamp<?", (key_id, now - 30 * 60 * 1000))
            db.execute("INSERT OR REPLACE INTO catch_samples VALUES (?,?,?)", (key_id, now, total))
        else:
            db.execute("DELETE FROM catch_samples WHERE key_id=?", (key_id,))
        return report_row["version"] if report_row else None


def combined_report(rows, totals=None):
    return combine_days((json.loads(row["data"]) for row in rows), totals)


def combine_days(days, totals=None):
    summary = dict.fromkeys(COUNTS, 0)
    summary["active_days"] = 0
    fish_by_name = {}
    modes = {}
    sessions = []
    for daily in days:
        summary["active_days"] += 1
        counts = daily["summary"]
        for field in COUNTS:
            summary[field] += counts.get(field, 0)
        for fish in daily.get("fish", []):
            combined = fish_by_name.setdefault(fish["name"], {**fish, "count": 0, "radiant": 0})
            combined["count"] += fish["count"]
            combined["radiant"] += fish.get("radiant", 0)
            if RARITY_ORDER.get(fish.get("rarity"), 0) > RARITY_ORDER.get(combined.get("rarity"), 0):
                combined["rarity"] = fish["rarity"]
        for name, mode in daily.get("modes", {}).items():
            combined_mode = modes.setdefault(name, dict.fromkeys(MODE_COUNTS, 0))
            for field in MODE_COUNTS:
                combined_mode[field] += mode.get(field, 0)
        remaining = RECENT_SESSIONS_LIMIT - len(sessions)
        if remaining:
            sessions.extend(daily.get("sessions", [])[:remaining])
    fish = sorted(fish_by_name.values(), key=lambda item: (-item["count"], item["name"]))
    return {"summary": summary if totals is None else totals, "fish": fish, "modes": modes, "sessions": sessions}


def pond_report(db, key_id, day, today, prices):
    # Project historical records on demand, before limiting the displayed
    # session list. No migration or extra traffic on unchanged snapshots.
    selected = {}
    latest = None
    for row in db.execute("SELECT day,data FROM report_days WHERE key_id=? ORDER BY day DESC", (key_id,)):
        source = json.loads(row["data"])
        if latest is None and source.get("sessions"):
            latest = source["sessions"][0]
        value = pond_day(source)
        if value is not None:
            selected[row["day"]] = value
    full = combine_days(selected.values())
    if day == ALL_DAYS:
        daily = full
    elif day == RECENT_WEEK:
        first = (date.fromisoformat(today) - timedelta(days=WEEK_DAY_COUNT - 1)).isoformat()
        daily = combine_days(value for stamp, value in selected.items() if first <= stamp <= today)
    else:
        daily = selected.get(day)
    task = next(iter(full["sessions"]), None)
    names = {fish["name"] for fish in full["fish"]}
    return {
        "filterMode": POND_MODE, "daily": daily, "totals": full["summary"],
        "days": [{"day": stamp, "catches": value["summary"]["catches"]} for stamp, value in selected.items()],
        "latestSession": task, "latestIsCurrent": task is not None and latest == task,
        "insights": {
            "prices": {name: prices[name] for name in names if name in prices},
            "dates": {stamp: day_insights(value, prices) for stamp, value in selected.items()},
            "calendar": catch_calendar(selected),
        },
    }


def snapshot(path, requested_day=None, version=None, key_id=DEFAULT, logs_tag=None, mode=None):
    if mode not in (None, POND_MODE):
        raise Problem(400, "invalid_mode")
    now = datetime.now(CHINA_TZ)
    today = calendar_day(now)
    day = requested_day or today
    with transaction(path) as db:
        live = db.execute("SELECT * FROM live WHERE key_id=?", (key_id,)).fetchone()
        report = db.execute("SELECT * FROM report WHERE key_id=?", (key_id,)).fetchone()
        key = key_id + ":" + (report["version"] if report else "empty") + ":" + day + ":" + today
        if mode:
            key += ":" + mode
        data = {
            "keyId": key_id, "key": key, "calendarDate": now.date().isoformat(), "today": today, "day": day,
            "syncedAt": live["synced_at"] if live else None,
            "appOnline": bool(live and live["online"]),
            "running": bool(live["running"]) if live and live["running"] is not None else None,
        }
        log_text = live["logs"] if live else "[]"
        data["logsTag"] = sha(key_id + "|" + log_text)[:24]
        if logs_tag != data["logsTag"]:
            data["logs"] = json.loads(log_text)
        first = db.execute("SELECT stamp, catches FROM catch_samples WHERE key_id=? ORDER BY stamp LIMIT 1", (key_id,)).fetchone()
        if live and first and not mode:
            last = db.execute("SELECT catches FROM catch_samples WHERE key_id=? ORDER BY stamp DESC LIMIT 1", (key_id,)).fetchone()
            data["recent"] = {"seconds": (live["synced_at"] - first["stamp"]) // 1000,
                              "catches": last["catches"] - first["catches"]}
        if version != key:
            totals = json.loads(report["totals"]) if report else {}
            details = db.execute("SELECT data FROM report_details WHERE key_id=?", (key_id,)).fetchone()
            insights = json.loads(details["data"]) if details else {}
            if mode == POND_MODE:
                scoped = pond_report(db, key_id, day, today, insights.get("prices") or {})
                daily = scoped["daily"]
                # Alert baselines remain account-wide while changing filters.
                data["alertTotals"] = {k: totals.get(k, 0) for k in ("radiant_catches", "gold_rarity_catches")}
            elif day == ALL_DAYS:
                daily = combined_report(db.execute("SELECT data FROM report_days WHERE key_id=? ORDER BY day DESC", (key_id,)), totals)
            elif day == RECENT_WEEK:
                first_day = date.fromisoformat(today) - timedelta(days=WEEK_DAY_COUNT - 1)
                daily = combined_report(db.execute(
                    "SELECT data FROM report_days WHERE key_id=? AND day BETWEEN ? AND ? ORDER BY day DESC",
                    (key_id, first_day.isoformat(), today),
                ))
            else:
                selected = db.execute("SELECT data FROM report_days WHERE key_id=? AND day=?", (key_id, day)).fetchone()
                daily = json.loads(selected["data"]) if selected else None
            if not mode:
                latest_row = db.execute("SELECT data FROM report_days WHERE key_id=? ORDER BY day DESC LIMIT 1", (key_id,)).fetchone()
                latest_sessions = json.loads(latest_row["data"]).get("sessions", []) if latest_row else []
                scoped = {
                    "insights": insights, "totals": totals,
                    "days": [dict(row) for row in db.execute(
                        "SELECT day, catches FROM report_days WHERE key_id=? ORDER BY day DESC", (key_id,)
                    )],
                    "daily": daily,
                    "latestSession": latest_sessions[0] if latest_sessions else None,
                }
            summary = daily["summary"] if daily else {}
            duration = summary.get("duration_secs", 0)
            data["report"] = {
                **scoped,
                "updatedAt": report["updated_at"] if report else None,
                "catchesPerHour": summary.get("catches", 0) * 3600 / duration if duration else None,
            }
    return data


def estimate(day, prices):
    """Match the dashboard defaults: 65/30/5, keep radiant fish and cook normal pairs."""
    direct = soup_base = 0
    cookable = 0
    lowest = None
    for fish in day.get("fish", []):
        price = prices.get(fish.get("name")) or {}
        stars = price.get("stars") or []
        n = max(0, fish.get("count", 0) - fish.get("radiant", 0))
        if not n or len(stars) != 3:
            continue
        unit = (stars[0] * 65 + stars[1] * 30 + stars[2] * 5) / 100
        direct += n * unit
        if price.get("quality") == "normal" and price.get("cook"):
            cookable += n
            soup_base += n * unit
            lowest = min(lowest, unit) if lowest is not None else unit
    if cookable % 2:
        soup_base -= lowest
    return int(direct + .5), int(direct + soup_base * .2 + .5)


def elapsed_seconds(stamp, now):
    if not stamp:
        return None
    try:
        if isinstance(stamp, (float, int)):
            moment = stamp / 1000 if stamp > 10**11 else stamp
        else:
            dt = datetime.fromisoformat(stamp.replace("Z", "+00:00"))
            moment = (dt if dt.tzinfo else dt.replace(tzinfo=CHINA_TZ)).timestamp()
        return max(0, int(now / 1000 - moment))
    except (ValueError, TypeError, OverflowError, AttributeError, OSError):
        return None


def client_access(key, notice=""):
    """Display an upgrade hint on older apps without changing saved key settings."""
    info = public_key(key)
    if notice:
        # 2.1.x renders this server-customizable line on both platforms. Preserve
        # the countdown placeholder and custom text, including trial durations.
        base = info["timeText"] or ("剩余 {剩余}" if info["expiresAt"] else "长期有效")
        if info["expiresAt"] and "{剩余}" not in base:
            base += " · 剩余 {剩余}"
        info["timeText"] = f"{base} · {notice}"
    return info


def status(db, key, notice=""):
    key_id = key["key_id"]
    now = now_ms()
    today = datetime.fromtimestamp(now / 1000, CHINA_TZ).date().isoformat()
    row = db.execute("""SELECT l.synced_at, l.online, l.running, l.logs, r.totals,
        d.data AS daily, i.data AS insights FROM access_keys a
        LEFT JOIN live l ON l.key_id=a.key_id
        LEFT JOIN report r ON r.key_id=a.key_id
        LEFT JOIN report_days d ON d.key_id=a.key_id AND d.day=?
        LEFT JOIN report_details i ON i.key_id=a.key_id WHERE a.key_id=?""", (today, key_id)).fetchone()
    day = json.loads(row["daily"] or "{}")
    latest = day.get("sessions") or []
    if not latest:
        for old in db.execute("SELECT data FROM report_days WHERE key_id=? AND day<? ORDER BY day DESC", (key_id, today)):
            latest = json.loads(old["data"]).get("sessions") or []
            if latest:
                break
    # Both collectors send sessions newest first. Keep the same task across
    # midnight and when idle, regardless of the legacy daily averages below.
    task = latest[0] if latest and isinstance(latest[0], dict) else {}
    task_catches = task.get("catches")
    if type(task_catches) is not int or task_catches < 0:
        task_catches = None
    task_secs = task.get("duration_secs")
    if type(task_secs) is not int or task_secs < 0:
        task_secs = 0
    task_rate = round(task_catches * 3600 / task_secs, 1) if task_catches is not None and task_secs else None
    fish = task.get("lastCatch") if task_catches != 0 else None
    if not isinstance(fish, dict):
        fish = {}
    synced = row["synced_at"]
    online = bool(row["online"] and synced and now - synced < 35000)
    source_state = ("waiting" if not synced else "stale" if now - synced >= 35000
                    else "online" if row["online"] else "unavailable")
    running = active_fishing(task, online and row["running"])
    finished = finished_task(latest)
    if not finished and latest and day.get("sessions") and len(latest) <= 2:
        prev = db.execute("SELECT data FROM report_days WHERE key_id=? AND day<? ORDER BY day DESC LIMIT 1",
                          (key_id, today)).fetchone()
        if prev:
            finished = finished_task(json.loads(prev["data"]).get("sessions") or [])
    summary = day.get("summary") or {}
    pond = (day.get("modes") or {}).get(POND_MODE) or {}
    pond_catches = pond.get("catches")
    if pond_catches is None:
        pond_catches = sum(s.get("catches", 0) for s in day.get("sessions", []) if s.get("mode") == POND_MODE)
    daily_secs = summary.get("duration_secs", 0)
    direct, soup = estimate(day, json.loads(row["insights"] or "{}").get("prices") or {})
    error = next((r for r in reversed(json.loads(row["logs"] or "[]")) if r.get("level") == "error"), None)
    data = {
        **client_access(key, notice), "serverTime": now, "deviceName": key["device_name"], "today": today,
        "syncState": source_state,
        "online": online, "running": running, "mode": task.get("mode"), "durationSecs": task_secs,
        "taskId": task_ref(task), "taskStatus": task.get("status"), "taskStartedAt": task.get("startedAt"),
        "taskEndedAt": task.get("endedAt") if task.get("status") in FINISHED_STATES else None,
        "taskStopReason": task.get("stopReason"), "lastFinishedTask": finished,
        "taskCatches": task_catches, "taskCatchesPerHour": task_rate,
        "todayPondCatches": pond_catches,
        "todayCatches": summary.get("catches", 0), "totalCatches": json.loads(row["totals"] or "{}").get("catches", 0),
        "catchesPerHour": task_rate if running and task_secs else (
            round(summary.get("catches", 0) * 3600 / daily_secs, 1) if daily_secs else None),
        "lastFish": fish.get("name"), "lastFishRarity": fish.get("rarity"),
        "lastFishRadiant": bool(fish.get("radiant")), "lastFishTime": fish.get("time"),
        "lastCastNo": fish.get("cast"), "secondsSinceLastCatch": elapsed_seconds(fish.get("time"), now),
        "estimatedIncomeDirect": direct, "estimatedIncomeSoup": soup, "syncedAt": synced,
        "lastErrorId": sha(encode_json(error))[:16] if error else None,
    }
    # Only the clock and the moving age of the last fish change while idle.
    # The cursor is opaque, carries no credential and is scoped to this key.
    stable = {k: v for k, v in data.items() if k not in ("serverTime", "secondsSinceLastCatch")}
    data["statusTag"] = sha(encode_json(stable))[:24]
    return data


class StatusChanges:
    """Short, authenticated waits. No open SQLite handles while a phone is idle."""

    def __init__(self):
        self.lock = threading.Lock()
        self.listeners = {}
        self.capacity = threading.BoundedSemaphore(192)

    @contextmanager
    def subscribe(self, key_id):
        if not self.capacity.acquire(blocking=False):
            # A saturated wait pool must not deny a valid account a fresh read.
            yield None
            return
        signal = threading.Event()
        try:
            with self.lock:
                group = self.listeners.setdefault(key_id, set())
                if len(group) < 16:
                    group.add(signal)
                else:
                    signal = None
            yield signal
        finally:
            with self.lock:
                group = self.listeners.get(key_id)
                if group is not None:
                    group.discard(signal)
                    if not group:
                        self.listeners.pop(key_id, None)
            self.capacity.release()

    def publish(self, key_id):
        with self.lock:
            for signal in self.listeners.get(key_id, ()):
                signal.set()


def checked_url(value, *, origin=False):
    """Only the operator can configure a public URL or source redirect."""
    value = value.strip()
    parts = urlsplit(value)
    if (parts.scheme != "https" or not parts.hostname or parts.username is not None
            or parts.password is not None or parts.query or parts.fragment or parts.port == 0
            or (origin and parts.path not in ("", "/"))
            or not re.fullmatch(r"[a-zA-Z0-9._:/~%+-]+", value)):
        raise ValueError("Expected a public HTTPS " + ("origin" if origin else "source URL"))
    return value.rstrip("/")


def download_code(public_url):
    """Build a QR module matrix locally. There is no outside QR service."""
    if not public_url:
        return None
    try:
        import qrcode
    except ImportError:
        return None
    qr = qrcode.QRCode(box_size=1, border=4)
    qr.add_data(public_url + "/downloads#android")
    qr.make(fit=True)
    return ["".join("1" if pixel else "0" for pixel in row) for row in qr.get_matrix()]


class DashboardServer(ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 64

    def __init__(self, port, state, config=None, *, bind="127.0.0.1", public_url="",
                 source_url=SOURCE_REPO, trust_proxy=False, downloads=None, grant_existing=False):
        state = Path(state)
        self.public_url = checked_url(public_url, origin=True) if public_url else ""
        self.public_host = urlsplit(self.public_url).netloc.lower()
        self.source_url = checked_url(source_url)
        if trust_proxy and not self.public_host:
            raise ValueError("Set --public-url before trusting a reverse proxy")
        self.trust_proxy = trust_proxy
        self.packages = package_catalog(WEB.parent, downloads)
        self.download_qr = download_code(self.public_url) if "V1ewMaaPetit.apk" in self.packages else None
        self.suaf_downloads = {name: suaf_download(downloads or WEB.parent / "downloads", name) for name in SUAF_DOWNLOADS}
        # Both clients send the same version-only User-Agent. For split
        # releases only advertise a platform-specific version once identified.
        self.client_versions = {m["platform"]:m["version"] for _,m in self.packages.values()}
        self.joint_release = (min(self.client_versions.values(),key=lambda s:tuple(map(int,s.split("."))))
                              if set(self.packages)==set(PACKAGES) else None)
        self.client_platforms = {}
        self.platform_lock = threading.Lock()
        self.web = WebBundle(self.packages, bool(self.suaf_downloads.get(SUAF_INSTALLER)))
        self.access = Access(load_config(state, config))
        self.changes = StatusChanges()
        self.database = state / "dashboard.sqlite3"
        initialize(self.database, grant_existing=grant_existing)
        super().__init__((bind, port), Handler)


def json_response(data, status_code=200, headers=()):
    return status_code, encode_json(data).encode(), "application/json; charset=utf-8", headers


def redirect(location, cookie=None):
    headers = [("Location", location)]
    if cookie:
        headers.append(("Set-Cookie", cookie))
    return 303, b"", "text/plain", headers


class WebBundle:
    """Only content-addressed files are immutable. Never cache a session or user data."""
    def __init__(self, packages, offer_strategy=False):
        self.files = {}
        self.versions = {}
        self.compressed = {}
        for name, mime in ASSETS.items():
            if name.endswith(".html"):
                continue
            raw = (WEB / name).read_bytes()
            self.versions[name] = hashlib.sha256(raw).hexdigest()[:20]
            self.files[name] = raw
            if name.endswith((".css", ".js", ".svg")):
                self.compressed[name] = gzip.compress(raw, compresslevel=7, mtime=0)
        for name in ("index.html", "login.html", "admin.html", "admin-login.html", "home.html", "downloads.html"):
            page = (WEB / name).read_text(encoding="utf-8")
            if name == "home.html" and not offer_strategy:
                page = re.sub(r'<a class="suaf-download".*?</a>', '', page, flags=re.S)
            # Keep relative paths valid both at the root and on the existing /fishing/ mount.
            page = re.sub(r'((?:href|src)="(?:/fishing/|\.\./)?)([\w.-]+)"',
                          lambda m: m[1] + m[2] + '?v=' + self.versions[m[2]] + '"' if m[2] in self.versions else m[0],
                          page)
            if name in ("home.html", "downloads.html"):
                for path, info in packages.values():
                    url = info["url"]
                    digest = info["sha256"]
                    # Ship the resume plan with the page. No catalog request
                    # blocks either download. The whole-file SHA remains full.
                    parts = "".join(p[:24] for p in info["_parts"])
                    page = page.replace(f'href="{url}"', f'href="{url}?v={digest[:20]}" '
                                        f'data-bytes="{info["bytes"]}" data-sha256="{digest}" '
                                        f'data-part-size="{PART_BYTES}" data-parts="{parts}"')
                    page = page.replace(f'{{{{{info["platform"]}_version}}}}', info["version"])
                    page = page.replace(f'{{{{{info["platform"]}_size}}}}', f'{info["bytes"]/1048576:.1f} MB')
                for missing in PACKAGES.keys() - packages.keys():
                    # A clean deployment has no binaries. Avoid offering broken links
                    # even if the visitor disabled JavaScript.
                    page = re.sub(r'<a class="home-link" href="/fishing/downloads/' + re.escape(missing) +
                                  r'" download="[^"]+">.*?</a>',
                                  '<span class="home-link" aria-disabled="true">尚未提供安装包</span>', page)
                page = re.sub(r"\{\{(?:windows|android)_(?:version|size)\}\}", "", page)
            self.files[name] = page.encode("utf-8")
            self.compressed[name] = gzip.compress(self.files[name], compresslevel=6, mtime=0)

    def response(self, name, request_headers, query=None):
        mime = ASSETS.get(name, "text/html; charset=utf-8")
        raw = self.files[name]
        headers = []
        encodings = request_headers.get("Accept-Encoding", "").lower()
        if name in self.compressed:
            headers.append(("Vary", "Accept-Encoding"))
            if accepts_gzip(encodings):
                headers.append(("Content-Encoding", "gzip"))
                raw = self.compressed[name]
        ver = self.versions.get(name)
        if ver:
            etag = f'W/"{ver}"'
            headers.append(("ETag", etag))
            if (query or {}).get("v") == [ver]:
                policy = "public, max-age=31536000, immutable"
            elif name.endswith(".webp"):
                policy = "public, max-age=86400"
            else:
                policy = "public, max-age=60, s-maxage=300"
            if request_headers.get("If-None-Match") == etag:
                return 304, b"", mime, headers, policy
        elif name in ("home.html", "downloads.html"):
            # Keep the public download markup byte-for-byte intact at the edge.
            policy = "public, no-transform, max-age=30, s-maxage=120, stale-if-error=600"
            etag = 'W/"' + hashlib.sha256(self.files[name]).hexdigest()[:20] + '"'
            headers.append(("ETag", etag))
            if request_headers.get("If-None-Match") == etag:
                return 304, b"", mime, headers, policy
        else:
            policy = "no-store"
        return 200, raw, mime, headers, policy


def accepts_gzip(encodings):
    for coding in encodings.lower().split(","):
        kind, _, q = coding.strip().partition(";")
        if kind.strip() == "gzip":
            return not re.search(r"q\s*=\s*0(?:\.0*)?(?:\s|$)", q)
    return False


class Handler(BaseHTTPRequestHandler):
    server_version = "FishingDashboard"
    sys_version = ""

    def setup(self):
        super().setup()
        self.connection.settimeout(15)

    def log_message(self, *args):
        pass

    def send_data(self, status, body=b"", content_type="text/plain; charset=utf-8", headers=(), cache="no-store"):
        if (content_type.startswith("application/json") and len(body) > 1024 and
                accepts_gzip(self.headers.get("Accept-Encoding", ""))):
            body = gzip.compress(body, compresslevel=3, mtime=0)
            headers = [*headers, ("Vary", "Accept-Encoding"), ("Content-Encoding", "gzip")]
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", cache)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Robots-Tag", "noindex, nofollow")
        self.send_header("Content-Security-Policy", "default-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'")
        for name, value in headers:
            self.send_header(name, value)
        self.end_headers()
        if self.command != "HEAD" and body:
            self.wfile.write(body)

    @property
    def access(self):
        return self.server.access

    def cookie(self, role, token, age):
        name = {"admin": ADMIN_COOKIE, "trial": TRIAL_COOKIE, "viewer": COOKIE}[role]
        local = urlsplit("//" + self.headers.get("Host", "")).hostname in LOCAL_HOSTS
        secure = "" if local and self.headers.get("X-Forwarded-Proto", "").lower() != "https" else "; Secure"
        same_site = "Lax" if role == "viewer" else "Strict"
        return f"{name}={token}; Path={BASE}; Max-Age={age}; HttpOnly{secure}; SameSite={same_site}"

    def session(self, db, role="viewer"):
        try:
            token = SimpleCookie(self.headers.get("Cookie", ""))[ADMIN_COOKIE if role == "admin" else COOKIE].value
        except (KeyError, CookieError):
            return None
        return self.access.session(db, role, token)

    def address(self):
        # The example proxy overwrites this header. Direct clients cannot
        # change the throttle key by setting a forwarding header.
        if self.server.trust_proxy and self.headers.get("Host", "").lower() == self.server.public_host:
            try:
                return str(ip_address(self.headers.get("X-Real-IP", "")))
            except ValueError:
                pass
        return self.client_address[0]

    def check_origin(self):
        origin = self.headers.get("Origin")
        if self.headers.get("Sec-Fetch-Site") == "cross-site":
            raise Problem(403, "cross_site")
        # Native form posts under no-referrer can send Origin: null. Only accept that
        # special case with a same-origin browser fetch-metadata signal.
        if origin == "null" and self.headers.get("Sec-Fetch-Site") == "same-origin":
            return
        if origin:
            parts = urlsplit(origin)
            host = self.headers.get("Host", "").lower()
            if (parts.scheme not in ("http", "https") or parts.netloc.lower() != host or
                    (host == self.server.public_host and parts.scheme != "https")):
                raise Problem(403, "cross_site")

    def body(self, maximum):
        size = int(self.headers.get("Content-Length", "0"))
        if size < 0 or size > maximum:
            raise Problem(413, "body_too_large")
        return self.rfile.read(size)

    def bearer(self):
        header = self.headers.get("Authorization", "")
        scheme, _, value = header.partition(" ")
        return value.strip() if scheme.lower() == "bearer" else ""

    def key_login(self, db, data, viewer, challenge=False):
        address = self.address()
        self.access.limits.check(address, "key_login")
        token = self.bearer() or string_field(data, "secret", "", 256)
        try:
            if challenge:
                return self.access.challenge(db, token, viewer)
            row = self.access.authenticate(db, token, data, viewer)
            self.touch(db, row["key_id"])
            return row
        except Problem as e:
            if e.code not in ("password_required", "setup_required", "already_configured"):
                self.access.limits.check(address, "key_login", True)
            raise

    def app_version(self):
        agent = APP_AGENT.fullmatch(self.headers.get("User-Agent", ""))
        if not agent:
            return None
        parts = tuple(map(int, agent[1].split(".")))
        return parts if len(parts) == 3 else parts + (0,)

    def require_current_windows(self, explicit=False):
        version = self.app_version()
        if (explicit and version is None) or (version is not None and version < tuple(map(int, MIN_WINDOWS.split(".")))):
            raise Problem(426, "windows_upgrade_required")

    def credentials(self, db, operation, permission, platform=None):
        token = self.bearer()
        # Only the original, write-only scheduled publisher may post without a
        # human login. It never grants a dashboard, a web ticket or a client session.
        if operation == "sync" and self.access.publisher:
            machine = token or self.headers.get("Authorization", "")
            if hmac.compare_digest(sha(machine), self.access.publisher):
                row = self.access.resolve(db, machine)
                if not usable(row) or not row["can_sync"]:
                    raise Problem(403, "permission_denied")
                return row
        row = self.access.client(db, token)
        if not row:
            raise Problem(401, "reauth_required")
        if not usable(row):
            raise Problem(403, "key_expired" if expired(row) else "key_disabled")
        # Old Windows and Android releases shared a version-only User-Agent.
        # Bind evidence per authenticated client session, never per access key.
        # An unclassified status poll may be an existing background phone.
        if operation in ("sync", "desktop"):
            platform = "windows"
        if platform and self.app_version() and not row["session_platform"]:
            if operation != "sync":
                db.execute("INSERT OR IGNORE INTO client_platform VALUES(?,?)",
                           (self.access.sign("client:" + token), platform))
                db.commit()
            row["session_platform"] = platform
        if platform == "windows" or row["session_platform"] == "windows":
            if (operation == "bearer" and platform is None and self.app_version()
                    and self.app_version() < tuple(map(int, MIN_WINDOWS.split(".")))):
                raise Problem(401, "windows_upgrade_required")
            self.require_current_windows(explicit=operation == "desktop")
        if permission and not row[permission]:
            raise Problem(403, "permission_denied")
        if not (row["can_view"] or row["can_sync"]):
            raise Problem(403, "permission_denied")
        self.touch(db, row["key_id"])
        return row

    def trial(self, db, claim):
        try:
            cookie = SimpleCookie(self.headers.get("Cookie", ""))[TRIAL_COOKIE].value
        except (KeyError, CookieError):
            cookie = ""
        value, _, signature = cookie.partition(".")
        headers = []
        if not re.fullmatch("[a-f0-9]{48}",value) or not signature.isascii() or not hmac.compare_digest(
                self.access.sign("trial-cookie:"+value), signature):
            value = secrets.token_hex(24)
            cookie = value+"."+self.access.sign("trial-cookie:"+value)
            headers.append(("Set-Cookie", self.cookie("trial", cookie, 1200)))
            if claim:
                return json_response({"error":"trial_cookie_required"}, 428, headers)
        info = self.access.trial(db, value, self.address(), claim)
        if claim and "secret" in info:
            headers.append(("Set-Cookie", self.cookie("trial", cookie, 1200)))
        if info.get("error") == "trial_cooldown":
            headers.append(("Retry-After", str(max(1, (info["nextAt"] - info["serverTime"] + 999) // 1000))))
            return json_response(info, 429, headers)
        return json_response(info, 409 if "error" in info else 200, headers)

    @staticmethod
    def touch(db, key_id):
        now = now_ms()
        row = db.execute("SELECT last_seen_at FROM access_keys WHERE key_id=?", (key_id,)).fetchone()
        if row and (row[0] or 0) < now - 60000:
            db.execute("UPDATE access_keys SET last_seen_at=? WHERE key_id=?", (now, key_id))

    def client_notice(self, platform=None):
        target = self.server.joint_release
        client = re.fullmatch(r"V1ewMaaPetit/([0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6})", self.headers.get("User-Agent", ""))
        if not target or not client:
            return ""
        current = tuple(map(int, client[1].split(".")))
        # Since 2.1.5, Android embeds live status in its snapshot. Windows
        # uses separate reads and is the only client that can upload.
        # Remember only a bounded, in-memory, per-session HMAC and platform.
        versions=self.server.client_versions
        if current >= (2,1,5) and len(set(versions.values()))>1 and self.bearer():
            key=self.access.sign("update-client:"+self.bearer())
            with self.server.platform_lock:
                seen=self.server.client_platforms
                if platform is not None:
                    if key not in seen and len(seen)>=2048:
                        seen.pop(next(iter(seen)))
                    seen[key]=platform
                platform=seen.get(key)
            target=versions.get(platform,target)
        if (2, 1, 0) <= current < tuple(map(int, target.split("."))):
            return f"可更新 {target} · 偏好设置→检查更新"
        return ""

    def live_status(self, query):
        notice = self.client_notice()
        after = query.get("after", [""])[0]
        wait = query.get("wait", ["0"])[0]
        if (after and not re.fullmatch(r"[0-9a-f]{24}", after)) or not re.fullmatch(r"[0-9]{1,2}", wait):
            raise Problem(400, "invalid_watch")
        # The legacy reverse proxy allows 15 s. Leave room for the round trip.
        seconds = min(int(wait), 9) if after and self.command == "GET" else 0
        with ExitStack() as listeners:
            wake = None
            with closing(database(self.server.database)) as db, db:
                row = self.credentials(db, "bearer", permission="can_view")
                if seconds:
                    # Subscribe before comparing. An upload in between cannot be lost.
                    wake = listeners.enter_context(self.server.changes.subscribe(row["key_id"]))
                if not db.in_transaction:
                    db.execute("BEGIN")
                current = status(db, row, notice)
            if wake is None or current["statusTag"] != after:
                return json_response(current)
            deadline = current["serverTime"] + seconds * 1000
            if current["syncState"] in ("online", "unavailable"):
                deadline = min(deadline, current["syncedAt"] + 35000)
            if current.get("expiresAt"):
                deadline = min(deadline, current["expiresAt"])
            wake.wait(max(0, deadline - now_ms()) / 1000)
        # The token, permission, and trial expiry may all have changed during the wait.
        with closing(database(self.server.database)) as db, db:
            row = self.credentials(db, "bearer", permission="can_view")
            if not db.in_transaction:
                db.execute("BEGIN")
            return json_response(status(db, row, notice))

    def get(self, db, route, query):
        if route == "connect":
            return self.server.web.response("login.html", self.headers)
        if route in ("admin", "admin/", "admin/login", "api/admin/keys"):
            session = self.session(db, "admin")
            if route == "admin/login":
                return redirect(BASE + "admin") if session else self.server.web.response("admin-login.html", self.headers)
            if route == "api/admin/keys":
                if not session:
                    raise Problem(401, "admin_required")
                return json_response({"keys": admin_keys(db), "serverTime": now_ms()})
            if not session:
                return redirect(BASE + "admin/login")
            return redirect(BASE + "admin") if route.endswith("/") else self.server.web.response("admin.html", self.headers)

        spaces = None
        if route == "api/v1/desktop-access":
            row = self.credentials(db, "desktop", None)
            current = now_ms()
            info = dict(public_key(row), serverTime=current, minimumVersion=MIN_WINDOWS)
            return json_response(info)
        if route == "api/v1/snapshot":
            mode = "android" if query.get("withStatus")==["1"] else "windows"
            row = self.credentials(db, "bearer", permission="can_view", platform=mode)
            key_id = row["key_id"]
        elif route in ("", "login", "api/snapshot", "api/viewer/keys"):
            spaces = self.access.spaces(db, self.session(db))
            key_id = spaces["activeKeyId"]
            if route == "login":
                return redirect(BASE) if key_id else self.server.web.response("login.html", self.headers)
            if not key_id:
                if route == "":
                    return redirect(BASE + "login")
                raise Problem(401, "login_required")
            self.touch(db, key_id)
            if route == "":
                return self.server.web.response("index.html", self.headers)
            if route == "api/viewer/keys":
                return json_response(spaces)
        else:
            raise Problem(404, "not_found")
        day = query.get("date", [None])[0]
        if day not in (None, ALL_DAYS, RECENT_WEEK):
            if not DAY_PATTERN.fullmatch(day):
                raise Problem(400, "invalid_date")
            date.fromisoformat(day)
        if not db.in_transaction:
            db.execute("BEGIN")
        data = snapshot(db, day, query.get("key", [None])[0], key_id, query.get("logsTag", [None])[0],
                        query.get("mode", [None])[0])
        if spaces is not None:
            data["viewer"] = spaces
        else:
            notice = self.client_notice("android" if query.get("withStatus")==["1"] else "windows")
            data["access"] = client_access(row, notice)
            data["serverTime"] = now_ms()
            if query.get("withStatus") == ["1"]:
                data["liveStatus"] = status(db, row, notice)
        return json_response(data)

    def login(self, db, role, data, as_json=False):
        if role == "admin":
            self.access.limits.check(self.address(), role)
            if not hmac.compare_digest(sha(data.get("password","")), self.access.admin):
                self.access.limits.check(self.address(), role, True)
                return redirect(BASE + "admin/login?error=1")
        else:
            try:
                row = self.key_login(db, data, True)
            except Problem as error:
                if as_json or error.status == 429:
                    raise
                return redirect(BASE + "login?error=" + error.code)
        self.access.logout(db, role, self.session(db, role))
        token = self.access.new_session(db, role)
        if role == "viewer":
            self.access.bind(db, sha(token), row["key_id"])
        header = self.cookie(role,token,ADMIN_AGE if role == "admin" else VIEW_AGE)
        if as_json:
            return json_response({"ok": True}, headers=[("Set-Cookie",header)])
        return redirect(BASE + ("admin" if role == "admin" else ""), header)

    def viewer_change(self, db, route, data):
        session = self.session(db)
        headers = []
        if route == "redeem":
            self.access.limits.check(self.address(), "ticket")
            try:
                key_id = self.access.redeem(db, string_field(data, "ticket", "", 128, True))
            except Problem:
                self.access.limits.check(self.address(), "ticket", True)
                raise
            if not session:
                token = self.access.new_session(db, "viewer")
                headers.append(("Set-Cookie", self.cookie("viewer", token, VIEW_AGE)))
                session = self.access.session(db, "viewer", token)
        elif not session or not self.access.spaces(db, session)["activeKeyId"]:
            raise Problem(401, "login_required")
        elif route == "bind":
            key_id = self.key_login(db, data, True)["key_id"]
            session = self.session(db)
            if not session or not self.access.spaces(db, session)["activeKeyId"]:
                raise Problem(401, "login_required")
        else:
            key_id = string_field(data, "keyId", "", 64, True)
            if key_id not in {row["keyId"] for row in self.access.spaces(db, session)["keys"]}:
                raise Problem(403, "space_not_bound")
        sid = session["session_id"]
        if route == "remove":
            db.execute("DELETE FROM viewer_bindings WHERE session_id=? AND key_id=?", (sid, key_id))
            next_key = self.access.spaces(db, session)["activeKeyId"]
            db.execute("UPDATE viewer_sessions SET active_key_id=? WHERE session_id=?", (next_key, sid))
            if not next_key:
                self.access.logout(db, "viewer", session)
                headers.append(("Set-Cookie", self.cookie("viewer", "", 0)))
        else:
            self.access.bind(db, sid, key_id)
        refreshed = db.execute("SELECT * FROM viewer_sessions WHERE session_id=?", (sid,)).fetchone()
        return json_response(self.access.spaces(db, refreshed), headers=headers)

    def post(self, db, route, data):
        if route in ("login", "admin/login", "logout", "admin/logout"):
            role = "admin" if route.startswith("admin/") else "viewer"
            if route.endswith("logout"):
                self.access.logout(db, role, self.session(db, role))
                return redirect(BASE + ("admin/login" if role == "admin" else "login"), self.cookie(role, "", 0))
            return self.login(db, role, data)
        if route == "api/viewer/login":
            return self.login(db, "viewer", data, as_json=True)
        if route in ("api/auth/challenge", "api/auth/verify") and data.get("viewer") is not True:
            self.require_current_windows()
        if route == "api/auth/challenge":
            return json_response(self.key_login(db, data, data.get("viewer") is True, challenge=True))
        if route == "api/auth/verify":
            row = self.key_login(db, data, data.get("viewer") is True)
            secret = self.bearer() or string_field(data, "secret", "", 256, True)
            platform = ("android" if data.get("viewer") is True else "windows") if self.app_version() else None
            client = self.access.issue_client(db, secret, row, platform)
            return json_response(dict(public_key(row), valid=True, clientToken=client, serverTime=now_ms()))
        if route == "api/auth/logout":
            db.execute("DELETE FROM client_sessions WHERE session_hash=?",
                       (self.access.sign("client:" + self.bearer()),))
            return json_response({"ok":True})
        if route in ("api/trial/status","api/trial/claim"):
            return self.trial(db,route.endswith("claim"))
        if route == "api/auth/web-ticket":
            row = self.credentials(db, "bearer", permission="can_view")
            return json_response(self.access.ticket(db, row["key_id"]))
        if route.startswith("api/admin/"):
            if not self.session(db, "admin"):
                raise Problem(401, "admin_required")
            if route in ("api/admin/generate", "api/admin/keys"):
                action = "generate" if route.endswith("generate") else "create"
                return json_response(self.access.manage(db, action, data))
            match = re.fullmatch(r"api/admin/keys/([a-z0-9]{1,64})/(update|rotate|delete|reset-password)", route)
            if match:
                return json_response(self.access.manage(db, match[2], data, match[1]))
        if route in ("api/viewer/switch", "api/viewer/bind", "api/viewer/remove", "api/viewer/redeem"):
            return self.viewer_change(db, route.split("/")[-1], data)
        raise Problem(404, "not_found")

    def download_part(self, digest, index):
        # Map only to the two allowlisted artifacts. No URL-derived filename
        # ever reaches the filesystem, and an old page cannot mix releases.
        entry = next((item for item in self.server.packages.values()
                      if item[1]["sha256"] == digest), None)
        if entry is None or index >= len(entry[1]["_parts"]):
            self.send_data(404)
            return
        path, meta = entry
        etag = '"' + meta["_parts"][index] + '"'
        headers = [("ETag", etag)]
        cache = "public, max-age=31536000, immutable, no-transform"
        if self.headers.get("If-None-Match") == etag:
            self.send_data(304, headers=headers, cache=cache)
            return
        with path.open("rb") as stream:
            stream.seek(index * PART_BYTES)
            block = stream.read(PART_BYTES)
        if hashlib.sha256(block).hexdigest() != meta["_parts"][index]:
            self.send_data(503)
            return
        self.send_data(200, block, "application/octet-stream", headers, cache)

    def download(self, name, version=None):
        name = LEGACY_PACKAGES.get(name, name)
        entry = self.server.suaf_downloads.get(name) if name in SUAF_DOWNLOADS else self.server.packages.get(name)
        if entry is None:
            self.send_data(404)
            return
        path, meta = entry
        size = meta["bytes"]
        etag = '"' + meta["sha256"] + '"'
        header = self.headers.get("Range") if self.headers.get("If-Range", etag) == etag else None
        positions = byte_range(header, size)
        if positions is None:
            self.send_data(416, headers=[("Content-Range", f"bytes */{size}")])
            return
        first, last = positions
        with path.open("rb") as f:
            if os.fstat(f.fileno()).st_size != size:
                self.send_data(503)
                return
            self.send_response(206 if header else 200)
            self.send_header("Content-Type", "application/octet-stream" if name in SUAF_DOWNLOADS else PACKAGES[name][1])
            self.send_header("Content-Disposition", f'attachment; filename="{name}"')
            self.send_header("Content-Length", str(last - first + 1))
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("ETag", etag)
            policy = "public, max-age=31536000, immutable" if version == meta["sha256"][:20] else "public, max-age=120, s-maxage=300"
            self.send_header("Cache-Control", policy + ", no-transform")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'")
            self.send_header("Referrer-Policy", "no-referrer")
            if header:
                self.send_header("Content-Range", f"bytes {first}-{last}/{size}")
            self.end_headers()
            if self.command == "HEAD":
                return
            f.seek(first)
            remaining = last - first + 1
            while remaining:
                chunk = f.read(min(remaining, 131072))
                if not chunk:
                    break
                self.wfile.write(chunk)
                remaining -= len(chunk)

    def dispatch(self):
        parsed = urlsplit(self.path)
        path = parsed.path
        host = self.headers.get("Host", "").lower()
        if not host or len(self.headers.get_all("Host", [])) != 1:
            raise Problem(400, "invalid_host")
        if host == self.server.public_host:
            if self.headers.get("X-Forwarded-Proto", "").lower() == "http":
                return 308, b"", "text/plain", [("Location", self.server.public_url + self.path)]
        elif (not re.fullmatch(r"(?:localhost|127\.0\.0\.1|\[::1\])(?::\d{1,5})?", host)
              or not ip_address(self.client_address[0]).is_loopback and self.server.public_host):
            raise Problem(400, "invalid_host")
        if self.command != "POST" and path == "/":
            return self.server.web.response("home.html", self.headers)
        if self.command != "POST" and path in (BASE.rstrip("/"), "/login", "/admin", "/admin/login"):
            dest = {"": "", "login": "login", "admin": "admin", "admin/login": "admin/login"}.get(path[1:], "")
            return redirect(BASE + dest)
        if self.command != "POST" and path in ("/downloads", "/downloads/"):
            return self.server.web.response("downloads.html", self.headers)
        if path.startswith(("/api/", "/downloads/")) or path in (
                "/healthz", "/connect", "/favicon.ico", "/favicon.svg", "/apple-touch-icon.png"):
            if path == "/connect":
                return redirect(BASE + "connect")
            path = BASE + path[1:]
        if not path.startswith(BASE):
            raise Problem(404, "not_found")
        route = path[len(BASE):]
        if self.command != "POST":
            query = parse_qs(parsed.query, max_num_fields=8)
            if route == "source":
                return redirect(self.server.source_url)
            if route == "api/download-qr":
                return json_response({"matrix": self.server.download_qr})
            if route == "maapetit":
                # A fixed navigation target, never derived from request parameters.
                return redirect("https://github.com/architect9331/MaaPetit")
            if route in ("home", "home.html"):
                return self.server.web.response("home.html", self.headers)
            if route in ("downloads", "downloads/", "downloads.html"):
                return self.server.web.response("downloads.html", self.headers)
            if route == "favicon.svg":
                return redirect(BASE + "viewmaapetit.png")
            if route == "healthz":
                return json_response({"ok": True})
            if route == "api/v1/status":
                return self.live_status(query)
            if route == "api/downloads":
                return json_response({meta["platform"]: {k:v for k,v in meta.items() if k != "_parts"}
                                      for _, meta in self.server.packages.values()})
            if route in ASSETS and not route.endswith(".html"):
                return self.server.web.response(route, self.headers, query)
            if route.startswith("downloads/"):
                match = PART_ROUTE.fullmatch(route)
                if match:
                    self.download_part(match[1], int(match[2]))
                    return None
                self.download(route[len("downloads/"):], query.get("v", [None])[0])
                return None
            with closing(database(self.server.database)) as db, db:
                return self.get(db, route, query)
        self.check_origin()
        raw = self.body(16 * 1024 * 1024 if route == "api/sync" else 8192)
        if route == "api/sync":
            raw = decode_upload(raw, self.headers.get("Content-Encoding", "").strip().lower())
        if route in ("login", "logout", "admin/login", "admin/logout"):
            form = parse_qs(raw.decode("utf-8"), max_num_fields=8)
            data = {k: v[0] for k,v in form.items()}
            data["secret"] = data.get("secret", data.get("password",""))
            data["setup"] = data.get("setup") == "true"
        else:
            if route.startswith(("api/admin/", "api/viewer/", "api/trial/", "api/auth/")) and self.headers.get_content_type() != "application/json":
                raise Problem(415, "json_required")
            data = json.loads(raw or b"{}",
                              parse_constant=lambda _: (_ for _ in ()).throw(ValueError("non-finite value")))
            if not isinstance(data, dict):
                raise Problem(400, "object_required")
        if route == "api/sync":
            self.require_current_windows()
            with transaction(self.server.database, True) as db:
                row = self.credentials(db, "sync", permission="can_sync")
                version = store_upload(db, data, row["key_id"])
            # Notify only after the transaction has committed successfully.
            self.server.changes.publish(row["key_id"])
            return json_response({"reportVersion": version, "keyId": row["key_id"], "acceptGzip": True,
                                  "access": client_access(row, self.client_notice("windows")), "serverTime": now_ms()})
        if route in ("login","api/viewer/login","api/viewer/bind","api/auth/challenge","api/auth/verify"):
            with closing(database(self.server.database)) as db, db:
                return self.post(db,route,data)
        with transaction(self.server.database, True) as db:
            return self.post(db, route, data)

    def do_GET(self):
        try:
            response = self.dispatch()
            if response is None:
                return
        except Problem as error:
            headers = [("Retry-After", "60")] if error.status == 429 else ()
            info = {"error": error.code, "valid": False}
            if error.code == "windows_upgrade_required":
                info.update(minimumVersion=MIN_WINDOWS, mandatory=True, downloadUrl="/downloads#windows")
            response = json_response(info, error.status, headers)
        except (AttributeError, TypeError, KeyError, ValueError, OverflowError, RecursionError, sqlite3.IntegrityError):
            response = json_response({"error": "invalid_request"}, 400)
        except sqlite3.OperationalError:
            response = json_response({"error": "storage_unavailable"}, 503)
        except (ConnectionError, TimeoutError):
            return
        try:
            self.send_data(*response)
        except (ConnectionError, TimeoutError):
            pass

    do_POST = do_GET
    do_HEAD = do_GET


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--state", type=Path, required=True)
    parser.add_argument("--port", type=int, default=8787)
    parser.add_argument("--bind", choices=("127.0.0.1", "0.0.0.0"), default="127.0.0.1")
    parser.add_argument("--public-url", default=os.environ.get("VMP_PUBLIC_URL", ""),
                        help="Public HTTPS origin, for example https://fish.example.org")
    parser.add_argument("--source-url", default=os.environ.get("VMP_SOURCE_URL") or SOURCE_REPO,
                        help="HTTPS link to the corresponding source for this deployment")
    parser.add_argument("--trust-proxy", action="store_true",
                        default=os.environ.get("VMP_TRUST_PROXY") == "1",
                        help="Only behind a private reverse proxy that sets X-Real-IP")
    parser.add_argument("--downloads", type=Path, help="Directory containing optional installers")
    parser.add_argument("--grant-existing-space-rights", action="store_true",
                        help="Once only: grant view and sync access on each enabled, unexpired key in its own space")
    args = parser.parse_args()
    state = args.state.expanduser().resolve()
    if os.name == "posix":
        os.umask(0o077)
    if state.is_relative_to(WEB.resolve()):
        parser.error("Keep private state outside the web directory")
    if args.downloads and args.downloads.resolve() == state:
        parser.error("Downloads and private state must use different directories")
    try:
        server = DashboardServer(args.port, state, bind=args.bind, public_url=args.public_url,
                                 source_url=args.source_url, trust_proxy=args.trust_proxy,
                                 downloads=args.downloads, grant_existing=args.grant_existing_space_rights)
    except (OSError, ValueError) as error:
        parser.error(str(error))
    with server:
        site = server.public_url or f"http://127.0.0.1:{server.server_port}"
        print(f"Dashboard {site}/fishing/ | Admin {site}/fishing/admin", flush=True)
        print(f"Private state: {state}", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
