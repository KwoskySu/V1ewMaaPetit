"""Local SQLite storage for dashboard credentials, space membership and sessions."""

import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import string
import tempfile
import threading
import time
from collections import deque
from contextlib import closing
from datetime import datetime
from pathlib import Path
from ipaddress import ip_address, ip_network


DEFAULT = "default"
TRIAL_INTERVAL = 20 * 60 * 1000
CLIENT_LIFETIME = 90 * 86400000
PASSWORD_ITERATIONS = 600000
VIEW_AGE = 7 * 86400
ADMIN_AGE = 8 * 3600
SESSION_TABLES = {"viewer": "viewer_sessions", "admin": "admin_sessions"}
SECRET_PATTERN = re.compile(r"[a-zA-Z0-9]{6,64}")


class Problem(Exception):
    def __init__(self, status, code):
        super().__init__(code)
        self.status, self.code = status, code


def now_ms():
    return int(time.time() * 1000)


def sha(value):
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def write_private(path, value):
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".dashboard-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as out:
            out.write(value)
            out.flush()
            os.fsync(out.fileno())
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def load_config(state, supplied=None):
    """Never replace existing viewer/publisher verifiers when provisioning admin access."""
    state = Path(state)
    state.mkdir(mode=0o700, parents=True, exist_ok=True)
    path = state / "server.json"
    config = json.loads(path.read_text(encoding="utf-8-sig")) if path.is_file() else {}
    config.update(supplied or {})
    changed = not path.exists()
    if not config.get("session_key"):
        config["session_key"] = secrets.token_hex(32)
        changed = True
    if not config.get("admin_sha256"):
        password = secrets.token_urlsafe(27)
        write_private(state / "管理员口令.txt", password + "\n")
        config["admin_sha256"] = sha(password)
        changed = True
    for field in ("admin_sha256", "publisher_sha256", "viewer_sha256"):
        if config.get(field) and not re.fullmatch(r"[a-fA-F0-9]{64}", config[field]):
            raise ValueError("Invalid verifier: " + field)
    if changed:
        write_private(path, json.dumps(config, ensure_ascii=False, indent=2) + "\n")
    return config


def database(path):
    db = sqlite3.connect(path, timeout=10)
    db.row_factory = sqlite3.Row
    db.execute("PRAGMA foreign_keys = ON")
    return db


# Only these fixed identifiers enter DDL. Legacy data (including JSON) is copied verbatim.
TABLES = {
    "report_days": ("day TEXT NOT NULL, catches INTEGER NOT NULL, data TEXT NOT NULL", "day"),
    "report": ("id INTEGER NOT NULL CHECK (id=1), version TEXT NOT NULL, updated_at TEXT, totals TEXT NOT NULL", "id"),
    "live": ("id INTEGER NOT NULL CHECK (id=1), synced_at INTEGER NOT NULL, online INTEGER NOT NULL, running INTEGER, logs TEXT NOT NULL", "id"),
    "report_details": ("id INTEGER NOT NULL CHECK (id=1), data TEXT NOT NULL", "id"),
    "catch_samples": ("stamp INTEGER NOT NULL, catches INTEGER NOT NULL", "stamp"),
}


def initialize(path, *, grant_existing=False):
    with closing(database(path)) as db, db:
        db.execute("PRAGMA journal_mode=WAL")
        # No executescript: keep DDL and every legacy row in the same transaction.
        db.execute("BEGIN IMMEDIATE")
        db.execute("""CREATE TABLE IF NOT EXISTS access_keys (
            key_id TEXT PRIMARY KEY, label TEXT NOT NULL, key_hash TEXT, key_prefix TEXT NOT NULL,
            can_view INTEGER NOT NULL, can_sync INTEGER NOT NULL, enabled INTEGER NOT NULL,
            notes TEXT NOT NULL DEFAULT '', device_name TEXT NOT NULL DEFAULT '',
            created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, last_seen_at INTEGER,
            last_sync_at INTEGER, expires_at INTEGER
        )""")
        db.execute("CREATE UNIQUE INDEX IF NOT EXISTS access_keys_hash ON access_keys(key_hash)")
        stamp = now_ms()
        db.execute("""INSERT OR IGNORE INTO access_keys
            (key_id,label,key_prefix,can_view,can_sync,enabled,created_at,updated_at)
            VALUES ('default','默认空间','旧版口令',1,1,1,?,?)""", (stamp, stamp))
        for name, (definition, primary) in TABLES.items():
            old = [r["name"] for r in db.execute(f"PRAGMA table_info({name})")]
            if "key_id" in old:
                continue
            if old:
                expected = [field.strip().split()[0] for field in definition.split(",")]
                if set(old) != set(expected):
                    raise ValueError("Unexpected legacy schema, migration canceled: " + name)
                db.execute(f"ALTER TABLE {name} RENAME TO legacy_{name}")
            db.execute(f"""CREATE TABLE {name} (
                key_id TEXT NOT NULL REFERENCES access_keys(key_id) ON DELETE CASCADE,
                {definition}, PRIMARY KEY(key_id,{primary}))""")
            if old:
                fields = ",".join(expected)
                db.execute(f"INSERT INTO {name}(key_id,{fields}) SELECT ?,{fields} FROM legacy_{name}", (DEFAULT,))
                if db.execute(f"SELECT count(*) FROM legacy_{name}").fetchone()[0] != db.execute(
                        f"SELECT count(*) FROM {name}").fetchone()[0]:
                    raise ValueError("Migration row count mismatch")
                db.execute(f"DROP TABLE legacy_{name}")
        db.execute("""UPDATE access_keys SET last_sync_at=(SELECT synced_at FROM live WHERE key_id='default')
                      WHERE key_id='default' AND last_sync_at IS NULL""")
        db.execute("""CREATE TABLE IF NOT EXISTS viewer_sessions (
            session_id TEXT PRIMARY KEY, expires_at INTEGER NOT NULL,
            active_key_id TEXT REFERENCES access_keys(key_id) ON DELETE SET NULL)""")
        db.execute("""CREATE TABLE IF NOT EXISTS viewer_bindings (
            session_id TEXT NOT NULL REFERENCES viewer_sessions(session_id) ON DELETE CASCADE,
            key_id TEXT NOT NULL REFERENCES access_keys(key_id) ON DELETE CASCADE,
            linked_at INTEGER NOT NULL, PRIMARY KEY(session_id,key_id))""")
        db.execute("CREATE INDEX IF NOT EXISTS bindings_space ON viewer_bindings(key_id)")
        db.execute("""CREATE TABLE IF NOT EXISTS admin_sessions (
            session_id TEXT PRIMARY KEY, expires_at INTEGER NOT NULL)""")
        db.execute("""CREATE TABLE IF NOT EXISTS web_tickets (
            ticket_hash TEXT PRIMARY KEY, key_id TEXT NOT NULL REFERENCES access_keys(key_id) ON DELETE CASCADE,
            expires_at INTEGER NOT NULL)""")
        # v3 is additive. Existing reports and key verifiers keep their original IDs.
        cols = {r["name"] for r in db.execute("PRAGMA table_info(access_keys)")}
        for field, definition in (
                ("key_type", "TEXT NOT NULL DEFAULT 'regular'"),
                ("trial_minutes", "INTEGER"), ("claimed_at", "INTEGER"), ("started_at", "INTEGER"),
                ("time_text", "TEXT NOT NULL DEFAULT ''")):
            if field not in cols:
                db.execute(f"ALTER TABLE access_keys ADD COLUMN {field} {definition}")
        if not db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='key_passwords'").fetchone():
            # A pre-v3 login never proved a password. Do this once, not on each service restart.
            db.execute("DELETE FROM viewer_sessions")
            db.execute("DELETE FROM web_tickets")
        db.execute("""CREATE TABLE IF NOT EXISTS key_passwords (
            credential TEXT PRIMARY KEY,
            key_id TEXT NOT NULL REFERENCES access_keys(key_id) ON DELETE CASCADE,
            salt BLOB NOT NULL, verifier BLOB NOT NULL, iterations INTEGER NOT NULL, created_at INTEGER NOT NULL)""")
        db.execute("CREATE INDEX IF NOT EXISTS password_space ON key_passwords(key_id)")
        db.execute("""CREATE TABLE IF NOT EXISTS client_sessions (
            session_hash TEXT PRIMARY KEY,
            credential TEXT NOT NULL REFERENCES key_passwords(credential) ON DELETE CASCADE,
            key_id TEXT NOT NULL REFERENCES access_keys(key_id) ON DELETE CASCADE,
            can_view INTEGER NOT NULL, can_sync INTEGER NOT NULL, expires_at INTEGER NOT NULL)""")
        db.execute("CREATE INDEX IF NOT EXISTS client_space ON client_sessions(key_id)")
        db.execute("CREATE INDEX IF NOT EXISTS client_expiry ON client_sessions(expires_at)")
        # A separate table keeps the legacy client_sessions schema readable
        # during a rollback. Never infer a platform for an entire shared key.
        db.execute("""CREATE TABLE IF NOT EXISTS client_platform (
            session_hash TEXT PRIMARY KEY REFERENCES client_sessions(session_hash) ON DELETE CASCADE,
            platform TEXT NOT NULL CHECK(platform IN ('windows','android')))""")
        db.execute("CREATE TABLE IF NOT EXISTS permission_migrations (name TEXT PRIMARY KEY, applied_at INTEGER NOT NULL)")
        if grant_existing and db.execute("INSERT OR IGNORE INTO permission_migrations VALUES ('space-view-sync-227', ?)", (stamp,)).rowcount:
            # Opt-in for self-hosters. A normal upgrade preserves existing read-only keys.
            # Later explicit restrictions by the administrator remain in force.
            db.execute("""UPDATE access_keys SET can_view=1, can_sync=1, updated_at=?
                          WHERE key_type IN ('regular','trial') AND enabled=1
                          AND (expires_at IS NULL OR expires_at>?) AND (can_view=0 OR can_sync=0)""",
                       (stamp, stamp))
            # Only the same current credential can inherit the grant. In
            # particular, never merge the old default viewer/publisher roles.
            db.execute("""UPDATE client_sessions SET can_view=1, can_sync=1
                          WHERE expires_at>? AND (can_view=0 OR can_sync=0) AND EXISTS (
                              SELECT 1 FROM access_keys k WHERE k.key_id=client_sessions.key_id
                              AND k.key_hash=client_sessions.credential AND k.enabled=1
                              AND k.key_type IN ('regular','trial') AND (k.expires_at IS NULL OR k.expires_at>?))""",
                       (stamp, stamp))
        db.execute("""CREATE TABLE IF NOT EXISTS trial_cooldowns (
            fingerprint TEXT PRIMARY KEY, next_at INTEGER NOT NULL)""")
        db.execute("CREATE INDEX IF NOT EXISTS trial_next ON trial_cooldowns(next_at)")
        db.execute("DELETE FROM trial_cooldowns WHERE next_at<=?", (stamp,))
        db.execute("DELETE FROM client_sessions WHERE expires_at<=?", (stamp,))
        if db.execute("PRAGMA foreign_key_check").fetchone():
            raise ValueError("Invalid dashboard foreign key")
        db.execute("PRAGMA user_version=3")


class Limit:
    """Track only failed authentication attempts, with bounded memory per origin."""
    def __init__(self):
        self.entries = {}
        self.lock = threading.Lock()

    def check(self, address, operation, failed=False):
        now = time.monotonic()
        bucket = (address, operation)
        with self.lock:
            if failed and len(self.entries) >= 4096 and bucket not in self.entries:
                self.entries.pop(next(iter(self.entries)))
            values = self.entries.get(bucket)
            if values is not None:
                while values and values[0] <= now - 60:
                    values.popleft()
                if len(values) >= (8 if operation == "admin" else 15):
                    raise Problem(429, "rate_limited")
            if failed:
                self.entries.setdefault(bucket, deque()).append(now)


def expired(row):
    return row["expires_at"] is not None and row["expires_at"] <= now_ms()


def usable(row):
    return bool(row and row["enabled"] and not expired(row))


def public_key(row):
    return {"keyId": row["key_id"], "label": row["label"], "canView": bool(row["can_view"]),
            "canSync": bool(row["can_sync"]),
            "enabled": bool(row["enabled"]), "expiresAt": row["expires_at"],
            "keyType": row["key_type"], "trialMinutes": row["trial_minutes"], "trialStartedAt": row["started_at"],
            "timeText": row["time_text"]}


def admin_keys(db):
    items = []
    for row in db.execute("""SELECT a.*, r.totals, l.online, l.running,
        EXISTS(SELECT 1 FROM key_passwords p WHERE p.key_id=a.key_id) AS has_secondary
        FROM access_keys a LEFT JOIN report r ON r.key_id=a.key_id LEFT JOIN live l ON l.key_id=a.key_id
        ORDER BY a.key_id='default' DESC,a.created_at DESC,a.key_id"""):
        online = bool(row["online"] and (row["last_sync_at"] or 0) > now_ms() - 35000)
        items.append(dict(public_key(row), passwordSet=bool(row["has_secondary"]), claimedAt=row["claimed_at"],
                          keyPrefix=row["key_prefix"], notes=row["notes"],
                          deviceName=row["device_name"], createdAt=row["created_at"], updatedAt=row["updated_at"],
                          lastSeenAt=row["last_seen_at"], lastSyncAt=row["last_sync_at"], online=online,
                          running=bool(online and row["running"]), totalCatches=json.loads(row["totals"] or "{}").get("catches", 0)))
    return items


def string_field(data, key, fallback, maximum, required=False):
    value = data.get(key, fallback)
    if not isinstance(value, str) or len(value.strip()) > maximum or (required and not value.strip()):
        raise Problem(400, "invalid_" + key)
    return value.strip()


def expiry_value(value):
    if value is None or value == "":
        return None
    if isinstance(value, str):
        try:
            dt = datetime.fromisoformat(value.replace("Z", "+00:00"))
            if dt.tzinfo is None:
                raise ValueError()
            value = int(dt.timestamp() * 1000)
        except (TypeError, ValueError, OverflowError, OSError):
            raise Problem(400, "invalid_expiry")
    if type(value) is not int or not 0 <= value < 253402300800000:
        raise Problem(400, "invalid_expiry")
    return value


def make_secret(data):
    kind = data.get("kind", "custom" if "secret" in data else "strong")
    if kind == "custom":
        value = string_field(data, "secret", "", 64, True)
        if not SECRET_PATTERN.fullmatch(value):
            raise Problem(400, "invalid_secret")
        return value
    digits = kind == "digits"
    length = data.get("length", 12 if digits else 24)
    if kind not in ("digits", "strong") or type(length) is not int or not (
            6 <= length <= 32 if digits else 20 <= length <= 24):
        raise Problem(400, "invalid_length")
    alphabet = string.digits if digits else string.ascii_letters + string.digits
    while True:
        value = "".join(secrets.choice(alphabet) for _ in range(length))
        if digits or (not value.isdigit() and not value.isalpha()):
            return value


class Access:
    def __init__(self, config):
        self.secret = bytes.fromhex(config["session_key"])
        self.admin = config["admin_sha256"].lower()
        self.viewer = (config.get("viewer_sha256") or "").lower()
        self.publisher = (config.get("publisher_sha256") or "").lower()
        self.limits = Limit()
        self.hash_slots = threading.BoundedSemaphore(3)

    def sign(self, value):
        return hmac.new(self.secret, value.encode(), hashlib.sha256).hexdigest()

    def token_hash(self, token):
        return self.sign("access:" + token)

    def resolve(self, db, token):
        if not token or len(token) > 256:
            return None
        digest = sha(token)
        viewer = hmac.compare_digest(self.viewer, digest)
        publisher = hmac.compare_digest(self.publisher, digest)
        if viewer or publisher:
            # Keep the two original capabilities separate even though the data space is shared.
            row = dict(db.execute("SELECT * FROM access_keys WHERE key_id='default'").fetchone())
            row["can_view"] = bool(viewer and row["can_view"])
            row["can_sync"] = bool(publisher and row["can_sync"])
            return row
        return db.execute("SELECT * FROM access_keys WHERE key_hash=?", (self.token_hash(token),)).fetchone()

    def identify(self, db, token, viewer=False):
        row = self.resolve(db, token)
        if not row:
            raise Problem(401, "invalid_key")
        if not usable(row):
            raise Problem(403, "key_expired" if expired(row) else "key_disabled")
        if not (row["can_view"] or (not viewer and row["can_sync"])):
            raise Problem(403, "permission_denied")
        if row["key_type"] == "trial" and not row["claimed_at"]:
            raise Problem(403, "trial_unissued")
        return row

    def challenge(self, db, token, viewer):
        self.identify(db, token, viewer)
        found = db.execute("SELECT 1 FROM key_passwords WHERE credential=?", (self.token_hash(token),)).fetchone()
        return {"step": "password" if found else "setup"}

    def authenticate(self, db, token, data, viewer):
        """Prove the key and password. Never let a challenge reserve a key or start a trial."""
        before = self.identify(db, token, viewer)
        tag = self.token_hash(token)
        saved = db.execute("SELECT * FROM key_passwords WHERE credential=?", (tag,)).fetchone()
        password = data.get("secondary")
        if not isinstance(password, str) or not password:
            raise Problem(401, "password_required" if saved else "setup_required")
        if len(password) > 128 or "\x00" in password:
            raise Problem(400, "password_format")
        setting = data.get("setup") is True
        if not saved:
            if not setting:
                raise Problem(401, "setup_required")
            if len(password.strip()) < 8 or password.strip() == token:
                raise Problem(400, "password_format")
            if password != data.get("confirmation"):
                raise Problem(400, "password_mismatch")
            salt, iterations = secrets.token_bytes(16), PASSWORD_ITERATIONS
        else:
            if setting:
                raise Problem(409, "already_configured")
            salt, iterations = saved["salt"], saved["iterations"]
        # Do the expensive operation outside the SQLite write lock. A second
        # lookup inside the transaction also protects resets and concurrent setup.
        with self.hash_slots:
            verifier = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, iterations)
        if saved and not hmac.compare_digest(saved["verifier"], verifier):
            raise Problem(401, "invalid_secondary")
        if not db.in_transaction:
            db.execute("BEGIN IMMEDIATE")
        row = self.identify(db, token, viewer)
        if before["key_id"] != row["key_id"]:
            raise Problem(401, "invalid_key")
        current = db.execute("SELECT * FROM key_passwords WHERE credential=?", (tag,)).fetchone()
        if saved and (not current or not hmac.compare_digest(current["verifier"], verifier)):
            raise Problem(401, "reauth_required")
        if not saved:
            if current:
                raise Problem(409, "already_configured")
            stamp = now_ms()
            db.execute("INSERT INTO key_passwords VALUES(?,?,?,?,?,?)",
                       (tag, row["key_id"], salt, verifier, iterations, stamp))
            if row["key_type"] == "trial" and row["started_at"] is None:
                expiry = stamp + row["trial_minutes"] * 60000
                db.execute("""UPDATE access_keys SET started_at=?,expires_at=?,updated_at=?
                           WHERE key_id=? AND started_at IS NULL""", (stamp, expiry, stamp, row["key_id"]))
                row = self.identify(db, token, viewer)
        return row

    def issue_client(self, db, token, row, platform=None):
        raw = "vmp2." + secrets.token_urlsafe(32)
        stamp = now_ms()
        db.execute("DELETE FROM client_sessions WHERE expires_at<=?", (stamp,))
        db.execute("INSERT INTO client_sessions VALUES(?,?,?,?,?,?)",
                   (self.sign("client:"+raw), self.token_hash(token), row["key_id"],
                    row["can_view"], row["can_sync"], stamp + CLIENT_LIFETIME))
        if platform in ("windows", "android"):
            db.execute("INSERT INTO client_platform VALUES(?,?)", (self.sign("client:"+raw), platform))
        return raw

    def client(self, db, token):
        if not token.startswith("vmp2.") or len(token) > 128:
            return None
        stamp = now_ms()
        tag = self.sign("client:"+token)
        row = db.execute("""SELECT k.*, s.can_view AS session_view, s.can_sync AS session_sync,
                            s.expires_at AS session_until, p.platform AS session_platform
                            FROM client_sessions s JOIN access_keys k ON k.key_id=s.key_id
                            LEFT JOIN client_platform p ON s.session_hash=p.session_hash
                            WHERE s.session_hash=? AND s.expires_at>?""", (tag, stamp)).fetchone()
        if not row:
            return None
        result = dict(row)
        for flag, granted in (("can_view","session_view"), ("can_sync","session_sync")):
            result[flag] = bool(row[flag] and row[granted])
        if usable(result) and row["session_until"] < stamp + CLIENT_LIFETIME - 86400000:
            db.execute("UPDATE client_sessions SET expires_at=? WHERE session_hash=?",
                       (stamp + CLIENT_LIFETIME, tag))
        return result

    def trial(self, db, device, address, claim=False):
        # One-way, domain-separated tags only. A shared public exit shares a cooldown.
        try:
            ip = ip_address(address)
            if ip.version == 6 and ip.ipv4_mapped:
                ip = ip.ipv4_mapped
            network = str(ip_network((ip, 64 if ip.version == 6 else 32), strict=False))
        except ValueError:
            raise Problem(400, "invalid_request")
        tags = (self.sign("trial-device:"+device), self.sign("trial-network:"+network))
        stamp = now_ms()
        db.execute("DELETE FROM trial_cooldowns WHERE next_at<=?", (stamp,))
        next_at = db.execute("SELECT MAX(next_at) FROM trial_cooldowns WHERE fingerprint IN (?,?)", tags).fetchone()[0]
        item = db.execute("""SELECT * FROM access_keys WHERE key_type='trial' AND enabled=1
                            AND claimed_at IS NULL AND key_hash IS NULL AND can_view=1
                            ORDER BY created_at, key_id LIMIT 1""").fetchone()
        info = {"available": bool(item), "serverTime": stamp, "nextAt": next_at,
                "trialMinutes": item["trial_minutes"] if item else None}
        if not claim:
            return info
        if next_at:
            return dict(info, error="trial_cooldown")
        if not item:
            return dict(info, error="trial_empty")
        # Reserve an empty space at creation but mint its secret only on claim.
        # The allocator and both cooldowns commit as one transaction.
        secret = self.generate(db, {"kind": "strong", "length": 24})
        result = db.execute("""UPDATE access_keys SET key_hash=?,key_prefix=?,claimed_at=?,updated_at=?
                               WHERE key_id=? AND claimed_at IS NULL AND key_hash IS NULL""",
                            (self.token_hash(secret), secret[:4]+"••••", stamp, stamp, item["key_id"]))
        if not result.rowcount:
            raise Problem(409, "trial_empty")
        info["nextAt"] = stamp + TRIAL_INTERVAL
        db.executemany("INSERT INTO trial_cooldowns(fingerprint,next_at) VALUES(?,?)",
                       [(tag, info["nextAt"]) for tag in tags])
        return dict(info, secret=secret)

    def generate(self, db, data):
        for _ in range(16):
            token = make_secret(data)
            if not self.resolve(db, token) and not hmac.compare_digest(self.admin, sha(token)):
                return token
            if "secret" in data or data.get("kind") == "custom":
                break
        raise Problem(409, "duplicate_secret")

    @staticmethod
    def revoke(db, key_id):
        db.execute("DELETE FROM viewer_bindings WHERE key_id=?", (key_id,))
        db.execute("DELETE FROM web_tickets WHERE key_id=?", (key_id,))
        db.execute("DELETE FROM client_sessions WHERE key_id=?", (key_id,))

    def manage(self, db, action, data, key_id=None):
        if action == "generate":
            if data.get("kind", "strong") not in ("digits", "strong") or "secret" in data:
                raise Problem(400, "invalid_kind")
            return {"secret": self.generate(db, data)}
        row = db.execute("SELECT * FROM access_keys WHERE key_id=?", (key_id,)).fetchone()
        if not row and action != "create":
            raise Problem(404, "unknown_key")
        stamp = now_ms()
        if action in ("delete", "reset-password"):
            if action == "delete" and key_id == DEFAULT:
                raise Problem(403, "default_protected")
            if data.get("confirm") != key_id:
                raise Problem(400, "confirmation_required")
            if action == "delete":
                db.execute("DELETE FROM access_keys WHERE key_id=?", (key_id,))
                return {"deleted": key_id}
            self.revoke(db, key_id)
            db.execute("DELETE FROM key_passwords WHERE key_id=?", (key_id,))
            db.execute("UPDATE access_keys SET updated_at=? WHERE key_id=?", (stamp,key_id))
            return {"reset": key_id}
        result = {}
        if action == "rotate":
            if row["key_type"] == "trial" and not row["claimed_at"]:
                raise Problem(409, "trial_unissued")
            secret = self.generate(db, data)
            result["secret"] = secret
            prefix = secret[:2 if len(secret)<12 else 4] + "••••"
            self.revoke(db,key_id)
            db.execute("DELETE FROM key_passwords WHERE credential=?", (row["key_hash"],))
            db.execute("UPDATE access_keys SET key_hash=?,key_prefix=?,updated_at=? WHERE key_id=?",
                       (self.token_hash(secret),prefix,stamp,key_id))
        if action in ("create","update"):
            fresh = action=="create"
            kind = data.get("keyType", "regular" if fresh else row["key_type"])
            if kind not in ("trial","regular") or (not fresh and kind!=row["key_type"]):
                raise Problem(400, "invalid_type")
            trial = kind=="trial"
            minutes = data.get("trialMinutes", None if fresh else row["trial_minutes"]) if trial else None
            if trial and (type(minutes) is not int or not 1 <= minutes <= 5256000):
                raise Problem(400, "invalid_duration")
            label = string_field(data,"label","" if fresh else row["label"],48,True)
            notes = string_field(data,"notes","" if fresh else row["notes"],500)
            custom = string_field(data,"timeText","" if fresh else row["time_text"],64)
            flags = []
            for prop, col, initial in (("canView","can_view",True),("canSync","can_sync",True),("enabled","enabled",True)):
                value = data.get(prop,initial if fresh else bool(row[col]))
                if type(value) is not bool:
                    raise Problem(400,"invalid_permissions")
                flags.append(value)
            if trial and fresh and not flags[0]:
                raise Problem(400,"trial_view_required")
            if trial:
                if data.get("expiresAt") not in (None,""):
                    raise Problem(400,"invalid_expiry")
                started = None if fresh else row["started_at"]
                expires = started + 60000*minutes if started else None
            else:
                expires = expiry_value(data.get("expiresAt", None if fresh else row["expires_at"]))
            if fresh:
                qty = data.get("quantity",1)
                if type(qty) is not int or not 1 <= qty <= (50 if trial else 1):
                    raise Problem(400, "invalid_quantity")
                if trial and "secret" in data:
                    raise Problem(400,"trial_auto_secret")
                if trial:
                    digest, prefix = None, "待领取"
                    result["created"] = qty
                else:
                    secret = self.generate(db, data)
                    result["secret"] = secret
                    digest = self.token_hash(secret)
                    prefix = secret[:2 if len(secret)<12 else 4] + "••••"
                for i in range(qty):
                    key_id=secrets.token_hex(12)
                    title = label if qty==1 else f"{label[:42]} {i+1:02d}"
                    db.execute("""INSERT INTO access_keys
                        (key_id,label,key_hash,key_prefix,can_view,can_sync,enabled,notes,created_at,
                         updated_at,expires_at,key_type,trial_minutes,time_text)
                        VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)""",
                        (key_id,title,digest,prefix,*flags,notes,stamp,stamp,expires,kind,minutes,custom))
            else:
                db.execute("""UPDATE access_keys SET label=?,notes=?,can_view=?,can_sync=?,enabled=?,
                    expires_at=?,updated_at=?,trial_minutes=?,time_text=? WHERE key_id=?""",
                    (label,notes,*flags,expires,stamp,minutes,custom,key_id))
                if (not flags[2] or expired(row) or (expires is not None and expires <= stamp)
                        or flags[:2] != [bool(row["can_view"]),bool(row["can_sync"])]):
                    self.revoke(db,key_id)
        result["key"] = public_key(db.execute("SELECT * FROM access_keys WHERE key_id=?", (key_id,)).fetchone())
        return result

    def new_session(self, db, role):
        expiry = int(time.time()) + (ADMIN_AGE if role == "admin" else VIEW_AGE)
        value = f"{expiry}.{secrets.token_hex(24)}"
        signature = self.sign(f"{role}:{self.admin if role == 'admin' else ''}:{value}")
        token = f"{value}.{signature}"
        for table in SESSION_TABLES.values():
            db.execute(f"DELETE FROM {table} WHERE expires_at<=?", (int(time.time()),))
        db.execute(f"INSERT INTO {SESSION_TABLES[role]} (session_id,expires_at) VALUES (?,?)", (sha(token), expiry))
        return token

    def session(self, db, role, token):
        try:
            expiry, nonce, sign = token.split(".")
            if int(expiry) <= time.time() or not nonce or not sign.isascii():
                return None
        except (ValueError, TypeError):
            return None
        sid = sha(token)
        value = f"{expiry}.{nonce}"
        expected = self.sign(f"{role}:{self.admin if role == 'admin' else ''}:{value}")
        if not hmac.compare_digest(sign, expected):
            return None
        return db.execute(f"SELECT * FROM {SESSION_TABLES[role]} WHERE session_id=? AND expires_at>?",
                          (sid, int(time.time()))).fetchone()

    def logout(self, db, role, session):
        if session:
            sid = session["session_id"]
            if role == "viewer":
                db.execute("DELETE FROM viewer_bindings WHERE session_id=?", (sid,))
                db.execute("DELETE FROM viewer_sessions WHERE session_id=?", (sid,))
            else:
                db.execute("DELETE FROM admin_sessions WHERE session_id=?", (sid,))

    @staticmethod
    def bind(db, sid, key_id):
        db.execute("INSERT OR IGNORE INTO viewer_bindings VALUES(?,?,?)", (sid, key_id, now_ms()))
        db.execute("UPDATE viewer_sessions SET active_key_id=? WHERE session_id=?", (key_id, sid))

    def spaces(self, db, session):
        if not session:
            return {"activeKeyId": None, "keys": []}
        sid = session["session_id"]
        keys = [public_key(r) for r in db.execute("""SELECT k.* FROM viewer_bindings b
            JOIN access_keys k ON b.key_id=k.key_id WHERE b.session_id=? AND k.enabled AND k.can_view
            AND (k.expires_at IS NULL OR k.expires_at>?) ORDER BY b.linked_at,k.key_id""", (sid, now_ms()))]
        active = session["active_key_id"]
        if active not in {k["keyId"] for k in keys}:
            active = keys[0]["keyId"] if keys else None
        return {"activeKeyId": active, "keys": keys, "serverTime": now_ms()}

    def ticket(self, db, key_id):
        token = secrets.token_urlsafe(32)
        now = int(time.time())
        db.execute("DELETE FROM web_tickets WHERE expires_at<=?", (now,))
        db.execute("INSERT INTO web_tickets VALUES (?,?,?)", (sha(token), key_id, now + 45))
        return {"ticket": token, "expiresIn": 45}

    def redeem(self, db, token):
        digest = sha(token)
        row = db.execute("""SELECT k.* FROM web_tickets t JOIN access_keys k ON t.key_id=k.key_id
            WHERE t.ticket_hash=? AND t.expires_at>?""", (digest, int(time.time()))).fetchone()
        if not usable(row) or not row["can_view"]:
            raise Problem(401, "invalid_ticket")
        db.execute("DELETE FROM web_tickets WHERE ticket_hash=?", (digest,))
        return row["key_id"]
