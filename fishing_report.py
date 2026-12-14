"""Common math for cleaned MaaPetit sessions, including server-side mode selections."""

from datetime import datetime, timedelta, timezone

POND_MODE = "inland_lake"
POND_FIELDS = {
    "target_quality": ("all", "gold_priority", "gold_only"),
    "route_end_mode": ("turnaround", "stop"),
    "patrol_profile": ("line_contour_2d",),
}
CHINA_TZ = timezone(timedelta(hours=8))
COUNTS = ("casts", "catches", "sessions", "duration_secs", "purple_catches",
          "gold_rarity_catches", "radiant_catches", "new_catches", "unidentified_catches",
          "escaped", "timeouts")
MODE_COUNTS = ("casts", "catches", "sessions", "duration_secs", "purple_catches",
               "gold_rarity_catches", "radiant_catches")
RARITY_ORDER = {"blue": 1, "purple": 2, "gold": 3, "radiant": 4}


def merge_fish_lists(fish_lists):
    merged = {}
    for entries in fish_lists:
        for entry in entries:
            name = entry["name"]
            existing = merged.setdefault(name, {"name": name, "count": 0, "rarity": None, "radiant": 0})
            existing["count"] += entry["count"]
            existing["radiant"] += entry.get("radiant", 0)
            if RARITY_ORDER.get(entry.get("rarity"), 0) > RARITY_ORDER.get(existing.get("rarity"), 0):
                existing["rarity"] = entry["rarity"]
    return sorted(merged.values(), key=lambda item: (-item["count"], item["name"]))



def aggregate_day(sessions):
    """Rebuild from individual sessions before applying any display limit."""
    ordered = sorted(sessions, key=lambda item: item.get("startedAt") or "", reverse=True)
    summary = dict.fromkeys(COUNTS, 0)
    modes = {}
    for session in ordered:
        for field in COUNTS:
            summary[field] += session.get(field, 0)
        mode = session.get("mode") or "unknown"
        row = modes.setdefault(mode, dict.fromkeys(MODE_COUNTS, 0))
        for field in MODE_COUNTS:
            row[field] += session.get(field, 0)
        row["sessions"] += 1
    summary["sessions"] = len(ordered)
    return {
        "summary": summary,
        "fish": merge_fish_lists(session.get("fish", []) for session in ordered),
        "modes": modes, "sessions": ordered,
    }


def pond_day(day):
    """The MaaPetit task ID is authoritative. Fish species never imply a task."""
    sessions = [s for s in day.get("sessions", []) if s.get("mode") == POND_MODE]
    if sessions:
        return aggregate_day(sessions)
    # Early collectors could publish only the per-mode summary. Keep the
    # numbers without attributing fish, hours or income from other modes.
    row = (day.get("modes") or {}).get(POND_MODE)
    if not row or day.get("sessions"):
        return None
    summary = {key: row.get(key, 0) for key in COUNTS}
    return {"summary": summary, "fish": [], "sessions": [], "modes": {POND_MODE: row}}


def day_insights(day, prices):
    summary = day["summary"]
    hours = {}
    covered = 0
    for session in day["sessions"]:
        if session.get("hours"):
            covered += 1
        for hour, (catches, seconds) in session.get("hours", {}).items():
            bucket = hours.setdefault(hour, [0, 0])
            bucket[0] += catches
            bucket[1] += seconds
    revenue = [0, 0, 0]
    radiant_sale = 0
    for item in day["fish"]:
        price = prices.get(item["name"])
        if price:
            radiant = min(item["count"], item.get("radiant", 0))
            radiant_sale += radiant * price["stars"][2]
            for idx, value in enumerate(price["stars"]):
                revenue[idx] += value * (item["count"] - radiant)
    return {"hours": hours, "covered": covered, "sessions": summary["sessions"],
            "duration": summary["duration_secs"], "revenue": revenue, "radiantSale": radiant_sale}


def catch_calendar(days):
    """The ledger groups by start day, but a session's hour buckets can cross midnight."""
    calendar = {}
    for day in days.values():
        for session in day["sessions"]:
            try:
                start, end = (datetime.fromisoformat(session[name].replace("Z", "+00:00"))
                              for name in ("startedAt", "endedAt"))
            except (TypeError, AttributeError, ValueError):
                continue
            start, end = (t.astimezone(CHINA_TZ) if t.tzinfo else t.replace(tzinfo=CHINA_TZ)
                          for t in (start, end))
            first = start.replace(minute=0, second=0, microsecond=0)
            ambiguous = end < start or end - first >= timedelta(days=1)
            if not session.get("hours") or ambiguous:
                for stamp in (start, end):
                    calendar.setdefault(stamp.date().isoformat(), {"hours": {}})["partial"] = True
                continue
            for hour, (catches, seconds) in session["hours"].items():
                stamp = first + timedelta(hours=(int(hour) - start.hour) % 24)
                if stamp > end:
                    continue
                row = calendar.setdefault(stamp.date().isoformat(), {"hours": {}})
                slot = row["hours"].setdefault(hour, [0, 0])
                slot[0] += catches
                slot[1] += seconds
    return calendar
