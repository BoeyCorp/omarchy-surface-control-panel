#!/usr/bin/env python3
"""Microsoft 365 Calendar, Omaoutlook & Omateams aggregator for Omarchy Surface Control Panel.

Supports:
1. Live Microsoft 365 Calendar sync via Omaoutlook session & Outlook REST v2.0 API
   (https://outlook.office.com/api/v2.0/me/calendarview & /me/events)
2. Live Omaoutlook (/run/user/$UID/omaoutlook/status.json & calendar.json) & Omateams status
3. Microsoft 365 Published ICS feed URL (--ics-url or ~/.config/omarchy/surface-panel/m365.json)
   with RFC 5545 line unfolding, UTC/local datetime parsing, DAILY/WEEKLY/MONTHLY/YEARLY
   recurrence with BYDAY/BYMONTH/BYMONTHDAY/BYSETPOS/WKST, DURATION, EXDATE exclusions,
   all-day events (VALUE=DATE), ORGANIZER parsing, BUSYSTATUS mapping, and automatic
   Microsoft Teams, Zoom, and Google Meet meeting URL extraction.
4. Touch-friendly clipboard ICS pasting (--paste-ics-from-clipboard via wl-paste).
5. Local quick-events & reminders stored in ~/.local/state/omarchy/surface-panel/events.json
   (with --add-title / --add-offset-min / --add-duration-min and --delete-local-id).
"""

from __future__ import annotations

import argparse
import atexit
import concurrent.futures
import contextlib
import datetime as dt
import fcntl
import hashlib
import html
import ipaddress
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from html.parser import HTMLParser
from pathlib import Path
from typing import Any, Iterator
from zoneinfo import ZoneInfo

# ---------- constants ----------

# Meeting join URL patterns: Microsoft Teams, Zoom, Google Meet
MEETING_URL_PATTERNS = [
    re.compile(
        r"https://(?:teams\.microsoft\.com/l/meetup-join/[^\s<>\"')]+|teams\.live\.com/meet/[^\s<>\"')]+)",
        re.IGNORECASE,
    ),
    re.compile(
        r"https://(?:[a-zA-Z0-9-]+\.)?zoom\.us/(?:j|my|w)/[^\s<>\"')]+",
        re.IGNORECASE,
    ),
    re.compile(
        r"https://meet\.google\.com/[a-zA-Z0-9-]+(?:\?[^\s<>\"')]+)?",
        re.IGNORECASE,
    ),
]

WEEKDAYS = {"MO": 0, "TU": 1, "WE": 2, "TH": 3, "FR": 4, "SA": 5, "SU": 6}
VALID_BUSY_STATUSES = frozenset({"FREE", "TENTATIVE", "BUSY", "OOF"})

# HTTP safety bounds
MAX_ICS_BYTES = 10 * 1024 * 1024
MAX_API_PAGE_BYTES = 8 * 1024 * 1024
HTTP_CHUNK_BYTES = 65536
MAX_ICS_REDIRECTS = 5
ICS_HTTP_TIMEOUT = 8.0
M365_HTTP_TIMEOUT = 8.0
M365_CREATE_TIMEOUT = 6.0

# LevelDB / Snappy safety bounds
LEVELDB_TABLE_MAGIC = b"\x57\xfb\x80\x8b\x24\x75\x47\xdb"
MAX_LEVELDB_FILE_BYTES = 16 * 1024 * 1024
MAX_SNAPPY_OUT_BYTES = 4 * 1024 * 1024

M365_PAGE_SIZE = 250
M365_MAX_PAGES = 12

# Safety limits for RRULE expansion
MAX_OCCURRENCES = 400
MAX_RRULE_STEPS = 12000

_CONTROL_OR_SPACE_RE = re.compile(r"[\x00-\x1f\x7f\s]")
_CONTROL_CHAR_RE = re.compile(r"[\x00-\x1f\x7f]")
_ICS_UNESCAPE_RE = re.compile(r"\\([nN,;\\])")
_ICS_DURATION_RE = re.compile(
    r"^(?P<sign>[+-])?P(?:"
    r"(?P<weeks>\d+)W"
    r"|(?:(?P<days>\d+)D)?(?:T(?:(?P<hours>\d+)H)?(?:(?P<minutes>\d+)M)?(?:(?P<seconds>\d+)S)?)?"
    r")$",
    re.IGNORECASE,
)

# Capture original urlopen so production uses hardened openers while tests that
# patch urllib.request.urlopen continue to intercept network calls cleanly.
_ORIG_URLOPEN = urllib.request.urlopen


# ---------- XDG paths & private file I/O ----------

def runtime_dir() -> Path:
    xdg = os.environ.get("XDG_RUNTIME_DIR")
    if xdg:
        return Path(xdg)
    return Path(f"/run/user/{os.getuid()}")


def config_dir() -> Path:
    xdg = os.environ.get("XDG_CONFIG_HOME")
    base = Path(xdg) if xdg else (Path.home() / ".config")
    return base / "omarchy" / "surface-panel"


def state_dir() -> Path:
    xdg = os.environ.get("XDG_STATE_HOME")
    base = Path(xdg) if xdg else (Path.home() / ".local" / "state")
    return base / "omarchy" / "surface-panel"


def cache_dir() -> Path:
    xdg = os.environ.get("XDG_CACHE_HOME")
    base = Path(xdg) if xdg else (Path.home() / ".cache")
    return base / "omarchy-surface-panel"


def data_dir() -> Path:
    xdg = os.environ.get("XDG_DATA_HOME")
    return Path(xdg) if xdg else (Path.home() / ".local" / "share")


def private_dir(path: Path) -> Path:
    """Create `path` for this user only (0700). The panel keeps private data
    here: event bodies, attendees, meeting links, and the secret ICS URL."""
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        if not path.is_symlink():
            path.chmod(0o700)
    except OSError:
        pass
    return path


def write_private(path: Path, text: str) -> None:
    """Write `text` to `path` as 0600, atomically: a reader never sees half a
    file, and a file from an older version with wider modes is replaced."""
    private_dir(path.parent)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix="." + path.name + ".", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(text)
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def tighten_private_files() -> None:
    """Make the files that older versions wrote with the umask (often 0644)
    private: each one is rewritten only on its next change. Skips symlinks."""
    for path in (
        cache_dir() / "m365_omaoutlook_events.json",
        cache_dir() / "m365.ics",
        config_dir() / "m365.json",
        state_dir() / "events.json",
    ):
        try:
            if not path.parent.is_symlink() and path.parent.is_dir():
                path.parent.chmod(0o700)
            if not path.is_symlink() and path.is_file() and path.stat().st_mode & 0o077:
                path.chmod(0o600)
        except OSError:
            pass


@contextlib.contextmanager
def _local_events_lock(events_file: Path) -> Iterator[None]:
    """Exclusive advisory lock protecting read-modify-write on events.json."""
    private_dir(events_file.parent)
    lock_path = events_file.with_suffix(".lock")
    fd = os.open(lock_path, os.O_CREAT | os.O_RDWR, 0o600)
    try:
        with os.fdopen(fd, "r+", encoding="utf-8") as lock_fh:
            fcntl.flock(lock_fh.fileno(), fcntl.LOCK_EX)
            try:
                yield
            finally:
                fcntl.flock(lock_fh.fileno(), fcntl.LOCK_UN)
    except BaseException:
        raise


def read_json_safe(path: Path) -> dict[str, Any]:
    try:
        if path.is_file():
            data = json.loads(path.read_text(encoding="utf-8"))
            if isinstance(data, dict):
                return data
    except Exception:
        pass
    return {}


def read_json_any(path: Path) -> Any:
    try:
        if path.is_file():
            return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        pass
    return None


def read_omaoutlook_status() -> dict[str, Any]:
    raw = read_json_safe(runtime_dir() / "omaoutlook" / "status.json")
    return {
        "running": bool(raw.get("running", False)),
        "signedIn": bool(raw.get("signedIn", False)),
        "unread": int(raw.get("unread", 0) or 0),
        "visible": bool(raw.get("visible", False)),
        "title": str(raw.get("title", "") or ""),
        "url": str(raw.get("url", "") or ""),
        "updated": int(raw.get("updated", 0) or 0),
    }


# ---------- HTTP security, redirect handlers & bounded reading ----------

def _is_public_ip(addr: ipaddress.IPv4Address | ipaddress.IPv6Address) -> bool:
    if isinstance(addr, ipaddress.IPv6Address) and addr.ipv4_mapped is not None:
        addr = addr.ipv4_mapped
    return not (
        addr.is_private
        or addr.is_loopback
        or addr.is_link_local
        or addr.is_reserved
        or addr.is_multicast
        or addr.is_unspecified
    )


def validate_ics_url(raw_url: str, *, allow_empty: bool = False) -> tuple[str, str]:
    """Validate an ICS feed URL (allowing https:// or webcal://, no control chars
    or internal whitespace). Returns (normalized_https_url, error_message)."""
    if raw_url is None:
        return ("", "") if allow_empty else ("", "the ICS URL must start with https://")
    text = str(raw_url)
    if _CONTROL_CHAR_RE.search(text):
        return "", "the ICS URL contains control characters"
    trimmed = text.strip()
    if not trimmed:
        return ("", "") if allow_empty else ("", "the ICS URL must start with https://")
    if any(ch.isspace() for ch in trimmed):
        return "", "the ICS URL must not contain whitespace"

    normalized = trimmed
    if normalized.lower().startswith("webcal://"):
        normalized = "https://" + normalized[len("webcal://") :]

    try:
        parsed = urllib.parse.urlsplit(normalized)
        _ = parsed.port
    except ValueError:
        return "", "the ICS URL is not valid"

    if parsed.scheme.lower() != "https" or not parsed.hostname:
        return "", "the ICS URL must start with https://"
    if parsed.username is not None or parsed.password is not None or "@" in parsed.netloc:
        return "", "the ICS URL must not contain credentials"

    host = parsed.hostname.lower().rstrip(".")
    if host == "localhost" or host.endswith(".localhost"):
        return "", "the ICS URL host is not allowed"
    try:
        ip = ipaddress.ip_address(host)
    except ValueError:
        ip = None
    if ip is not None and not _is_public_ip(ip):
        return "", "the ICS URL points to a non-public address"

    return normalized, ""


def _validate_ics_remote_target(url: str, *, resolve_dns: bool = True) -> None:
    """Validate an HTTPS ICS target (or redirect target), optionally resolving DNS
    to block loopback/private/link-local/reserved IPs."""
    normalized, err = validate_ics_url(url, allow_empty=False)
    if err or normalized != url:
        raise ValueError(err or "invalid HTTPS URL")
    if not resolve_dns:
        return
    parsed = urllib.parse.urlsplit(normalized)
    host = parsed.hostname or ""
    try:
        ipaddress.ip_address(host)
        # Already validated as public IP literal above.
        return
    except ValueError:
        pass
    port = parsed.port or 443
    try:
        infos = socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
    except OSError as exc:
        raise ValueError(f"could not resolve host {host}: {exc}") from exc
    if not infos:
        raise ValueError(f"could not resolve host {host}")
    for info in infos:
        ip_str = info[4][0]
        # Strip IPv6 scope ID if present (e.g. fe80::1%eth0)
        ip_str = ip_str.split("%", 1)[0]
        try:
            addr = ipaddress.ip_address(ip_str)
        except ValueError as exc:
            raise ValueError(f"invalid resolved IP {ip_str!r}") from exc
        if not _is_public_ip(addr):
            raise ValueError(f"blocked redirect/target to non-public address {addr}")


class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    """Disallow HTTP redirects completely so Authorization headers are never leaked."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise urllib.error.HTTPError(
            req.full_url, code, f"redirect disallowed ({code})", headers, fp
        )


class _SafeHttpsRedirectHandler(urllib.request.HTTPRedirectHandler):
    """Allow bounded HTTPS-only redirects to public hosts only."""

    def __init__(self, max_redirects: int = MAX_ICS_REDIRECTS) -> None:
        self.max_redirects = max_redirects

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        hops = getattr(req, "_redirect_hops", 0) + 1
        if hops > self.max_redirects:
            raise urllib.error.HTTPError(
                req.full_url, code, f"too many redirects (>{self.max_redirects})", headers, fp
            )
        target = urllib.parse.urljoin(req.full_url, newurl)
        try:
            _validate_ics_remote_target(target, resolve_dns=True)
        except ValueError as exc:
            raise urllib.error.URLError(f"redirect blocked: {exc}") from exc
        next_req = super().redirect_request(req, fp, code, msg, headers, target)
        if next_req is not None:
            next_req._redirect_hops = hops  # type: ignore[attr-defined]
        return next_req


_NO_REDIRECT_OPENER = urllib.request.build_opener(_NoRedirectHandler())
_SAFE_ICS_OPENER = urllib.request.build_opener(_SafeHttpsRedirectHandler(MAX_ICS_REDIRECTS))


def _open_url(req: urllib.request.Request, opener: urllib.request.OpenerDirector, timeout: float) -> Any:
    if urllib.request.urlopen is not _ORIG_URLOPEN:
        return urllib.request.urlopen(req, timeout=timeout)
    return opener.open(req, timeout=timeout)


def _read_bounded(resp: Any, max_bytes: int, deadline: float) -> bytes:
    """Read an HTTP response in bounded chunks with a monotonic wall-clock deadline."""
    headers = getattr(resp, "headers", None)
    if headers is not None and hasattr(headers, "get"):
        cl = headers.get("Content-Length")
        if isinstance(cl, (str, bytes, int)):
            try:
                if int(cl) > max_bytes:
                    raise ValueError(f"response exceeded {max_bytes} bytes")
            except ValueError as exc:
                if "exceeded" in str(exc):
                    raise

    chunks: list[bytes] = []
    total = 0
    while True:
        if time.monotonic() > deadline:
            raise TimeoutError("HTTP response read exceeded deadline")
        to_read = min(HTTP_CHUNK_BYTES, max_bytes - total + 1)
        chunk = resp.read(to_read)
        if not chunk:
            break
        total += len(chunk)
        if total > max_bytes:
            raise ValueError(f"response exceeded {max_bytes} bytes")
        chunks.append(chunk)
    return b"".join(chunks)


# ---------- LevelDB / Snappy session reader ----------

def snappy_decompress(data: bytes, max_out: int = MAX_SNAPPY_OUT_BYTES) -> bytes:
    """Pure-Python Snappy block decompressor for reading LevelDB table blocks."""
    pos, n, shift, ulen = 0, len(data), 0, 0
    while pos < n:
        b = data[pos]
        pos += 1
        ulen |= (b & 0x7F) << shift
        if not (b & 0x80):
            break
        shift += 7
        if shift > 35:
            return b""
    if ulen > max_out:
        return b""
    out = bytearray()
    while pos < n and len(out) < ulen:
        tag = data[pos]
        pos += 1
        ttype = tag & 0x03
        if ttype == 0:
            length = (tag >> 2) + 1
            if length > 60:
                extra = length - 60
                if pos + extra > n:
                    break
                length = int.from_bytes(data[pos : pos + extra], "little") + 1
                pos += extra
            if pos + length > n or len(out) + length > max_out:
                break
            out.extend(data[pos : pos + length])
            pos += length
        else:
            if ttype == 1:
                if pos >= n:
                    break
                length = ((tag >> 2) & 0x07) + 4
                offset = ((tag & 0xE0) << 3) | data[pos]
                pos += 1
            elif ttype == 2:
                if pos + 2 > n:
                    break
                length = (tag >> 2) + 1
                offset = int.from_bytes(data[pos : pos + 2], "little")
                pos += 2
            else:
                if pos + 4 > n:
                    break
                length = (tag >> 2) + 1
                offset = int.from_bytes(data[pos : pos + 4], "little")
                pos += 4
            if offset <= 0 or offset > len(out) or len(out) + length > max_out:
                break
            for _ in range(length):
                out.append(out[-offset])
    return bytes(out)


def _read_varint(buf: bytes, idx: int) -> tuple[int, int]:
    val, shift = 0, 0
    n = len(buf)
    while idx < n:
        b = buf[idx]
        idx += 1
        val |= (b & 0x7F) << shift
        if not (b & 0x80):
            break
        shift += 7
        if shift > 63:
            break
    return val, idx


def read_leveldb_strings(ldb_dir: Path) -> str:
    """Reads text records from a LevelDB directory (.ldb, .sst, and .log files)."""
    if ldb_dir.is_symlink() or not ldb_dir.is_dir():
        return ""
    parts: list[str] = []
    for f in sorted(ldb_dir.iterdir()):
        if f.is_symlink() or not f.is_file() or f.suffix not in (".ldb", ".sst", ".log"):
            continue
        try:
            if f.stat().st_size > MAX_LEVELDB_FILE_BYTES:
                continue
            raw = f.read_bytes()
        except Exception:
            continue
        parts.append(raw.decode("utf-8", errors="ignore"))
        if f.suffix in (".ldb", ".sst") and len(raw) >= 48:
            try:
                footer = raw[-48:]
                if footer[-8:] != LEVELDB_TABLE_MAGIC:
                    continue
                i = 0
                _, i = _read_varint(footer, i)
                _, i = _read_varint(footer, i)
                idx_off, i = _read_varint(footer, i)
                idx_sz, i = _read_varint(footer, i)
                if idx_off >= 0 and idx_sz >= 0 and idx_off + idx_sz + 1 <= len(raw):
                    idx_blk = raw[idx_off : idx_off + idx_sz]
                    if raw[idx_off + idx_sz] == 1:
                        idx_blk = snappy_decompress(idx_blk, max_out=MAX_SNAPPY_OUT_BYTES)
                    if len(idx_blk) >= 4:
                        num_restarts = int.from_bytes(idx_blk[-4:], "little")
                        limit = len(idx_blk) - 4 * (1 + num_restarts)
                        q = 0
                        seen_blocks: set[tuple[int, int]] = set()
                        while 0 <= q < limit:
                            prev_q = q
                            _, q = _read_varint(idx_blk, q)
                            non_shared, q = _read_varint(idx_blk, q)
                            val_len, q = _read_varint(idx_blk, q)
                            q += non_shared
                            if q < 0 or q + val_len > limit or q + val_len <= prev_q:
                                break
                            val = idx_blk[q : q + val_len]
                            q += val_len
                            boff, vi = _read_varint(val, 0)
                            bsz, vi = _read_varint(val, vi)
                            block_key = (boff, bsz)
                            if block_key in seen_blocks:
                                continue
                            seen_blocks.add(block_key)
                            if boff >= 0 and bsz >= 0 and boff + bsz + 1 <= len(raw):
                                bdata = raw[boff : boff + bsz]
                                if raw[boff + bsz] == 1:
                                    bdata = snappy_decompress(bdata, max_out=MAX_SNAPPY_OUT_BYTES)
                                parts.append(bdata.decode("utf-8", errors="ignore"))
            except Exception:
                pass
    return "\n".join(parts)


# The last token read from the LevelDB, with the state of its files. In
# --serve mode, a sync reads the LevelDB again (about 0.1 s of CPU) only when
# its files changed or the token is near its expiry time.
_session_cache: dict[str, Any] = {"key": None, "token": "", "expires": 0}


def invalidate_session_cache() -> None:
    _session_cache.update(key=None, token="", expires=0)


def _has_outlook_calendar_scope(target: str) -> bool:
    """True when one whitespace-delimited scope token is https://outlook.office.com/Calendars*."""
    for token in str(target or "").split():
        try:
            parsed = urllib.parse.urlsplit(token)
        except ValueError:
            continue
        if (
            parsed.scheme.lower() == "https"
            and (parsed.hostname or "").lower() == "outlook.office.com"
            and parsed.path.startswith("/Calendars")
        ):
            return True
    return False


def leveldb_key(ldb_dir: Path) -> tuple:
    """Names, sizes and change times of the LevelDB files: a new value means
    that Omaoutlook wrote to its storage."""
    try:
        return tuple(
            sorted(
                (e.name, e.stat(follow_symlinks=False).st_size, e.stat(follow_symlinks=False).st_mtime_ns)
                for e in os.scandir(ldb_dir)
                if not e.is_symlink()
            )
        )
    except OSError:
        return ()


def get_omaoutlook_calendar_session() -> str:
    """Returns active Outlook session bearer from local omaoutlook storage if signed in."""
    ldb_dir = data_dir() / "omaoutlook" / "omaoutlook" / "QtWebEngine" / "outlook" / "Local Storage" / "leveldb"
    key = leveldb_key(ldb_dir)
    cache = _session_cache
    if cache["key"] is not None and cache["key"] == key:
        if not cache["token"]:
            return ""
        if cache["expires"] > time.time() + 60:
            return cache["token"]
    if not key:
        cache.update(key=key, token="", expires=0)
        return ""
    text = read_leveldb_strings(ldb_dir)
    if not text:
        cache.update(key=key, token="", expires=0)
        return ""
    best_tok = ""
    best_exp = int(time.time())
    for m in re.finditer(r"\{[^{}]*\"credentialType\":\"AccessToken\"[^{}]*\}", text):
        try:
            obj = json.loads(m.group(0))
            exp = int(obj.get("expiresOn", 0) or 0)
            target = str(obj.get("target", "") or "")
            secret = str(obj.get("secret", "") or "")
            if secret and exp > best_exp and _has_outlook_calendar_scope(target):
                best_exp = exp
                best_tok = secret
        except Exception:
            continue
    cache.update(key=key, token=best_tok, expires=best_exp if best_tok else 0)
    return best_tok


# ---------- Outlook REST v2.0 normalization & sync ----------

def normalize_m365_rest_item(
    item: dict[str, Any],
    local_tz: dt.tzinfo,
    window_start: dt.datetime | None = None,
    window_end: dt.datetime | None = None,
) -> dict[str, Any] | None:
    """Normalizes an Outlook REST v2.0 / Graph event object into our standard dict."""
    if not isinstance(item, dict):
        return None
    uid = str(item.get("Id") or item.get("id") or "")
    title = str(item.get("Subject") or item.get("subject") or "Untitled M365 Event")
    is_all_day = bool(item.get("IsAllDay") if "IsAllDay" in item else item.get("isAllDay", False))

    raw_start = item.get("Start") or item.get("start") or {}
    raw_end = item.get("End") or item.get("end") or {}
    start_str = raw_start.get("DateTime") or raw_start.get("dateTime") or "" if isinstance(raw_start, dict) else str(raw_start)
    end_str = raw_end.get("DateTime") or raw_end.get("dateTime") or "" if isinstance(raw_end, dict) else str(raw_end)
    start_tz_name = (
        str(raw_start.get("TimeZone") or raw_start.get("timeZone") or "UTC")
        if isinstance(raw_start, dict)
        else "UTC"
    )
    end_tz_name = (
        str(raw_end.get("TimeZone") or raw_end.get("timeZone") or start_tz_name)
        if isinstance(raw_end, dict)
        else start_tz_name
    )

    if not start_str:
        return None

    def _parse_iso(s: str, tz_name: str, all_day: bool) -> dt.datetime | None:
        clean = s.strip()
        if not clean:
            return None
        # Truncate fractional seconds past microseconds while preserving explicit offsets (+HH:MM/-HH:MM/Z).
        clean = re.sub(r"(\.\d{1,6})\d+", r"\1", clean)
        if clean.endswith(("Z", "z")):
            clean = clean[:-1] + "+00:00"
        try:
            parsed = dt.datetime.fromisoformat(clean)
        except Exception:
            return None
        if all_day:
            return parsed.replace(hour=0, minute=0, second=0, microsecond=0, tzinfo=local_tz)
        if parsed.tzinfo is not None:
            return parsed.astimezone(local_tz)
        if tz_name.upper() == "UTC":
            return parsed.replace(tzinfo=dt.timezone.utc).astimezone(local_tz)
        return parsed.replace(tzinfo=resolve_tzid(tz_name) or local_tz).astimezone(local_tz)

    start_dt = _parse_iso(start_str, start_tz_name, is_all_day)
    if not start_dt:
        return None
    end_dt = _parse_iso(end_str, end_tz_name, is_all_day) if end_str else None
    if not end_dt or end_dt <= start_dt:
        end_dt = start_dt + (dt.timedelta(days=1) if is_all_day else dt.timedelta(minutes=30))

    if window_start and end_dt < window_start:
        return None
    if window_end and start_dt > window_end:
        return None

    loc_obj = item.get("Location") or item.get("location")
    if isinstance(loc_obj, dict):
        location = str(loc_obj.get("DisplayName") or loc_obj.get("displayName") or "")
    else:
        location = str(loc_obj or "")

    raw_status = str(item.get("ShowAs") or item.get("showAs") or item.get("status") or "Busy").upper()
    status_map = {"FREE": "FREE", "TENTATIVE": "TENTATIVE", "BUSY": "BUSY", "OOF": "OOF", "WORKINGELSEWHERE": "BUSY"}
    status = status_map.get(raw_status, "BUSY")

    online_meeting = item.get("OnlineMeeting") or item.get("onlineMeeting")
    join_url = online_meeting.get("JoinUrl") or online_meeting.get("joinUrl") if isinstance(online_meeting, dict) else ""
    body_preview = str(item.get("BodyPreview") or item.get("bodyPreview") or "")
    teams_url = str(
        item.get("OnlineMeetingUrl")
        or item.get("onlineMeetingUrl")
        or join_url
        or extract_meeting_url(body_preview)
        or extract_meeting_url(location)
        or ""
    )

    org_obj = item.get("Organizer") or item.get("organizer")
    organizer = ""
    organizer_email = ""
    if isinstance(org_obj, dict):
        email_addr = org_obj.get("EmailAddress") or org_obj.get("emailAddress")
        if isinstance(email_addr, dict):
            organizer = str(email_addr.get("Name") or email_addr.get("name") or email_addr.get("Address") or email_addr.get("address") or "")
            organizer_email = str(email_addr.get("Address") or email_addr.get("address") or "")

    attendees: list[dict[str, str]] = []
    for att in item.get("Attendees") or item.get("attendees") or []:
        if not isinstance(att, dict):
            continue
        addr = att.get("EmailAddress") or att.get("emailAddress") or {}
        if not isinstance(addr, dict):
            addr = {}
        att_status = att.get("Status") or att.get("status") or {}
        attendees.append({
            "name": str(addr.get("Name") or addr.get("name") or addr.get("Address") or addr.get("address") or ""),
            "email": str(addr.get("Address") or addr.get("address") or ""),
            "type": str(att.get("Type") or att.get("type") or ""),
            "response": str(att_status.get("Response") or att_status.get("response") or "") if isinstance(att_status, dict) else "",
        })

    raw_body = item.get("Body") or item.get("body") or {}
    body_text = str(raw_body.get("Content") or raw_body.get("content") or "") if isinstance(raw_body, dict) else ""
    body_type = str(raw_body.get("ContentType") or raw_body.get("contentType") or "") if isinstance(raw_body, dict) else ""
    body_is_html = body_type.lower() == "html"
    response_obj = item.get("ResponseStatus") or item.get("responseStatus") or {}
    event_type = str(item.get("Type") or item.get("type") or "")
    details = {
        "body": "" if body_is_html else (body_text or body_preview),
        "bodyHtmlSource": body_text if body_is_html else "",
        "organizerEmail": organizer_email,
        "attendees": attendees,
        "categories": [str(c) for c in (item.get("Categories") or item.get("categories") or [])],
        "importance": str(item.get("Importance") or item.get("importance") or ""),
        "response": str(response_obj.get("Response") or response_obj.get("response") or "") if isinstance(response_obj, dict) else "",
        "isCancelled": bool(item.get("IsCancelled") or item.get("isCancelled") or False),
        "isRecurring": event_type.lower() in ("occurrence", "exception", "seriesmaster"),
    }

    return format_event_dict(
        uid=uid or f"m365-{int(start_dt.timestamp())}",
        title=title,
        start_dt=start_dt,
        end_dt=end_dt,
        location=location,
        teams_url=teams_url,
        status=status,
        source="m365",
        is_all_day=is_all_day,
        organizer=organizer,
        web_link=str(item.get("WebLink") or item.get("webLink") or ""),
        description=body_preview,
        details=details,
    )


def m365_pages(get_json: Any, url: str, max_pages: int = M365_MAX_PAGES) -> Any:
    """Yield each page of an Outlook REST list, following @odata.nextLink.
    Only links on the same API host are followed, so the token never goes
    to another host."""
    for _ in range(max_pages):
        payload = get_json(url)
        yield payload
        url = str(payload.get("@odata.nextLink") or "")
        if not url.startswith("https://outlook.office.com/api/"):
            return


def merge_partial_m365(fresh: list[dict[str, Any]], cached: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """The events of a partial calendarview sync, plus the cached events that it
    did not get again. calendarview pages come in start order, so a cached event
    that starts at or before the last fresh event and did not come again was
    deleted: it is dropped. Later cached events stay."""
    ids = {str(ev.get("id") or "") for ev in fresh}
    last_start = max((int(ev.get("startMs") or 0) for ev in fresh), default=0)
    merged = list(fresh)
    for ev in cached:
        if str(ev.get("id") or "") in ids:
            continue
        if int(ev.get("startMs") or 0) > last_start:
            merged.append(ev)
    merged.sort(key=lambda e: (e.get("startMs", 0), e.get("endMs", 0)))
    return merged


def union_m365_events(fresh: list[dict[str, Any]], cached: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Union unordered fallback (/me/events) results with cached events by id,
    without prefix-deleting older cached events."""
    ids = {str(ev.get("id") or "") for ev in fresh if ev.get("id")}
    merged = list(fresh)
    for ev in cached:
        eid = str(ev.get("id") or "")
        if eid and eid in ids:
            continue
        merged.append(ev)
    merged.sort(key=lambda e: (e.get("startMs", 0), e.get("endMs", 0)))
    return merged


def fetch_omaoutlook_m365_events(
    local_tz: dt.tzinfo,
    window_start: dt.datetime,
    window_end: dt.datetime,
) -> tuple[list[dict[str, Any]], str]:
    """Fetches live Microsoft 365 calendar events via the active omaoutlook session."""
    cache_file = private_dir(cache_dir()) / "m365_omaoutlook_events.json"

    token = get_omaoutlook_calendar_session()
    if not token:
        cached = read_json_safe(cache_file)
        items = cached.get("events", [])
        if isinstance(items, list) and items:
            return items, "cached (M365)"
        return [], ""

    start_iso = window_start.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    end_iso = window_end.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    select_cols = (
        "Id,Subject,Start,End,IsAllDay,Location,OnlineMeetingUrl,WebLink,BodyPreview,ShowAs,Organizer,"
        "Body,Attendees,Categories,Importance,ResponseStatus,IsCancelled,Type"
    )

    # The Outlook REST v2.0 API is retired for third-party app registrations,
    # but Outlook on the web still uses it with its own session token. That
    # token has the outlook.office.com audience, so Microsoft Graph refuses it
    # (401 "Invalid audience"). Checked on 2026-10-21: REST v2.0 answers 200.
    calendar_url = (
        f"https://outlook.office.com/api/v2.0/me/calendarview?startDateTime={start_iso}&endDateTime={end_iso}"
        f"&$orderby=Start/DateTime&$top={M365_PAGE_SIZE}&$select={select_cols}"
    )
    fallback_url = f"https://outlook.office.com/api/v2.0/me/events?$top=25&$select={select_cols}"

    out: list[dict[str, Any]] = []
    seen: set[str] = set()

    def get_json(url: str) -> dict[str, Any]:
        req = urllib.request.Request(
            url,
            headers={
                "Authorization": f"Bearer {token}",
                "Accept": "application/json",
                "Prefer": 'outlook.timezone="UTC", outlook.body-content-type="html"',
            },
        )
        deadline = time.monotonic() + M365_HTTP_TIMEOUT
        with _open_url(req, _NO_REDIRECT_OPENER, timeout=M365_HTTP_TIMEOUT) as resp:
            raw = _read_bounded(resp, MAX_API_PAGE_BYTES, deadline)
            data = json.loads(raw.decode("utf-8", errors="replace"))
            return data if isinstance(data, dict) else {}

    def take(payload: dict[str, Any]) -> None:
        for raw_item in payload.get("value", []):
            ev = normalize_m365_rest_item(raw_item, local_tz, window_start, window_end)
            if not ev:
                continue
            key = str(ev.get("id") or "") or f'{ev["title"]}|{ev["startMs"]}'
            if key not in seen:
                seen.add(key)
                out.append(ev)

    # Only a complete calendarview (last page has no @odata.nextLink) replaces
    # the cache. Partial pages merge via merge_partial_m365; /me/events fallback
    # unions by id without prefix-deleting older cached events.
    complete = False
    any_ok = False
    used_fallback = False
    last_payload: dict[str, Any] | None = None
    last_error = ""
    try:
        for payload in m365_pages(get_json, calendar_url):
            take(payload)
            last_payload = payload
            any_ok = True
        complete = any_ok and not str((last_payload or {}).get("@odata.nextLink") or "")
    except urllib.error.HTTPError as exc:
        if exc.code == 401:
            invalidate_session_cache()
        last_error = f"HTTP {exc.code}"
    except Exception as exc:
        last_error = str(exc) or type(exc).__name__

    if not any_ok:
        # calendarview failed: the 25 most recent events are better than none.
        try:
            take(get_json(fallback_url))
            any_ok = True
            used_fallback = True
        except urllib.error.HTTPError as exc:
            if exc.code == 401:
                invalidate_session_cache()
            if not last_error:
                last_error = f"HTTP {exc.code}"
        except Exception as exc:
            if not last_error:
                last_error = str(exc) or type(exc).__name__

    if complete:
        out.sort(key=lambda e: (e["startMs"], e["endMs"]))
        try:
            write_private(cache_file, json.dumps({"updatedMs": int(time.time() * 1000), "events": out}, indent=2) + "\n")
        except Exception:
            pass
        return out, "live (M365)"

    cached = read_json_safe(cache_file)
    items = cached.get("events", [])
    old = [ev for ev in items if isinstance(ev, dict)] if isinstance(items, list) else []
    if any_ok:
        if used_fallback:
            return union_m365_events(out, old), "cached (M365, partial sync)"
        return merge_partial_m365(out, old), "cached (M365, partial sync)"
    if old:
        return old, f"cached (M365: {last_error})" if last_error else "cached (M365)"
    if last_error:
        return [], f"error: M365 {last_error}"
    return [], ""


def create_m365_remote_event(title: str, start_dt: dt.datetime, end_dt: dt.datetime) -> dict[str, Any] | None:
    """Creates an event directly on the user's Microsoft 365 calendar if session is active."""
    token = get_omaoutlook_calendar_session()
    if not token:
        return None
    body = {
        "Subject": title,
        "Start": {
            "DateTime": start_dt.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S"),
            "TimeZone": "UTC",
        },
        "End": {
            "DateTime": end_dt.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S"),
            "TimeZone": "UTC",
        },
    }
    try:
        req = urllib.request.Request(
            "https://outlook.office.com/api/v2.0/me/events",
            data=json.dumps(body).encode("utf-8"),
            headers={
                "Authorization": f"Bearer {token}",
                "Content-Type": "application/json",
                "Accept": "application/json",
                "Prefer": 'outlook.timezone="UTC"',
            },
            method="POST",
        )
        deadline = time.monotonic() + M365_CREATE_TIMEOUT
        with _open_url(req, _NO_REDIRECT_OPENER, timeout=M365_CREATE_TIMEOUT) as resp:
            raw = _read_bounded(resp, MAX_API_PAGE_BYTES, deadline)
            created = json.loads(raw.decode("utf-8", errors="replace"))
            local_tz = start_dt.tzinfo or dt.timezone.utc
            return normalize_m365_rest_item(created, local_tz)
    except urllib.error.HTTPError as exc:
        if exc.code == 401:
            invalidate_session_cache()
        return None
    except Exception:
        return None


# ---------- ICS parsing & RRULE expansion ----------

def unfold_ics_lines(ics_text: str) -> list[str]:
    unfolded: list[str] = []
    for raw_line in ics_text.splitlines():
        if raw_line.startswith((" ", "\t")) and unfolded:
            unfolded[-1] += raw_line[1:]
        else:
            unfolded.append(raw_line.rstrip("\r"))
    return unfolded


def unescape_ics_text(val: str) -> str:
    def _repl(match: re.Match[str]) -> str:
        ch = match.group(1)
        return "\n" if ch in ("n", "N") else ch

    return _ICS_UNESCAPE_RE.sub(_repl, val).strip()


def parse_ics_duration(raw: str) -> dt.timedelta | None:
    """Parse an RFC 5545 DURATION value such as 'PT1H30M', 'P1D', 'P2W'."""
    val = (raw or "").strip()
    if not val or val.upper() in ("P", "+P", "-P", "PT", "+PT", "-PT"):
        return None
    m = _ICS_DURATION_RE.match(val)
    if not m:
        return None
    delta = dt.timedelta(
        weeks=int(m.group("weeks") or 0),
        days=int(m.group("days") or 0),
        hours=int(m.group("hours") or 0),
        minutes=int(m.group("minutes") or 0),
        seconds=int(m.group("seconds") or 0),
    )
    if m.group("sign") == "-":
        delta = -delta
    return delta if delta > dt.timedelta(0) else None


def extract_meeting_url(text: str) -> str:
    if not text:
        return ""
    for pattern in MEETING_URL_PATTERNS:
        match = pattern.search(text)
        if match:
            return match.group(0)
    return ""


def parse_organizer(key_part: str, val_part: str) -> str:
    """Extract display name (CN=) or email from ORGANIZER property."""
    cn_match = re.search(r'CN=(?:"([^"]+)"|([^;:]+))', key_part, re.IGNORECASE)
    if cn_match:
        cn = (cn_match.group(1) or cn_match.group(2) or "").strip()
        cn = unescape_ics_text(cn)
        if cn:
            return cn

    val = val_part.strip()
    email_match = re.search(r"(?:mailto:)?([^\s<>'\"\;\:]+@[^\s<>'\"\;\:]+)", val, re.IGNORECASE)
    if email_match:
        return email_match.group(1).strip()

    clean_val = re.sub(r"^mailto:", "", val, flags=re.IGNORECASE).strip()
    return unescape_ics_text(clean_val)


# Outlook ICS feeds name zones with Windows IDs ("AUS Eastern Standard Time").
# Map the common ones to IANA names; IANA names are used as they are.
WINDOWS_TZ = {
    "UTC": "UTC",
    "Coordinated Universal Time": "UTC",
    "GMT Standard Time": "Europe/London",
    "Greenwich Standard Time": "Atlantic/Reykjavik",
    "W. Europe Standard Time": "Europe/Berlin",
    "Romance Standard Time": "Europe/Paris",
    "Central Europe Standard Time": "Europe/Budapest",
    "Central European Standard Time": "Europe/Warsaw",
    "E. Europe Standard Time": "Europe/Chisinau",
    "FLE Standard Time": "Europe/Kiev",
    "GTB Standard Time": "Europe/Bucharest",
    "Russian Standard Time": "Europe/Moscow",
    "Arabian Standard Time": "Asia/Dubai",
    "India Standard Time": "Asia/Kolkata",
    "SE Asia Standard Time": "Asia/Bangkok",
    "China Standard Time": "Asia/Shanghai",
    "Singapore Standard Time": "Asia/Singapore",
    "Taipei Standard Time": "Asia/Taipei",
    "Tokyo Standard Time": "Asia/Tokyo",
    "Korea Standard Time": "Asia/Seoul",
    "W. Australia Standard Time": "Australia/Perth",
    "Aus Central W. Standard Time": "Australia/Eucla",
    "AUS Central Standard Time": "Australia/Darwin",
    "Cen. Australia Standard Time": "Australia/Adelaide",
    "E. Australia Standard Time": "Australia/Brisbane",
    "AUS Eastern Standard Time": "Australia/Sydney",
    "Tasmania Standard Time": "Australia/Hobart",
    "New Zealand Standard Time": "Pacific/Auckland",
    "Hawaiian Standard Time": "Pacific/Honolulu",
    "Alaskan Standard Time": "America/Anchorage",
    "Pacific Standard Time": "America/Los_Angeles",
    "US Mountain Standard Time": "America/Phoenix",
    "Mountain Standard Time": "America/Denver",
    "Central Standard Time": "America/Chicago",
    "Eastern Standard Time": "America/New_York",
    "Atlantic Standard Time": "America/Halifax",
    "SA Pacific Standard Time": "America/Bogota",
    "E. South America Standard Time": "America/Sao_Paulo",
    "South Africa Standard Time": "Africa/Johannesburg",
}


def resolve_tzid(tzid: str) -> dt.tzinfo | None:
    name = (tzid or "").strip().strip('"')
    if not name:
        return None
    for candidate in (name, WINDOWS_TZ.get(name, "")):
        if not candidate:
            continue
        try:
            return ZoneInfo(candidate)
        except Exception:
            continue
    return None


def tzid_from_params(key_part: str) -> str:
    match = re.search(r";TZID=(\"[^\"]*\"|[^;:]*)", key_part or "", re.IGNORECASE)
    return match.group(1).strip('"') if match else ""


def parse_ics_datetime(
    raw_val: str,
    local_tz: dt.tzinfo,
    tzid: str = "",
    convert: bool = True,
) -> dt.datetime | None:
    """Parse an ICS DATE or DATE-TIME value.

    A trailing "Z" means UTC. Otherwise the TZID zone applies, and a floating
    time (no TZID) uses local_tz. With convert=False the result stays in its
    source zone, so recurrence expansion keeps the source wall-clock time.
    """
    val = raw_val.strip()
    if not val:
        return None
    try:
        if len(val) == 8 and val.isdigit():
            d = dt.date(int(val[0:4]), int(val[4:6]), int(val[6:8]))
            return dt.datetime(d.year, d.month, d.day, 0, 0, 0, tzinfo=local_tz)

        is_utc = val.endswith(("Z", "z"))
        clean = val[:-1] if is_utc else val
        if "T" in clean:
            date_part, time_part = clean.split("T", 1)
            time_part = time_part[:6]
            parsed = dt.datetime(
                int(date_part[0:4]),
                int(date_part[4:6]),
                int(date_part[6:8]),
                int(time_part[0:2]),
                int(time_part[2:4]),
                int(time_part[4:6]) if len(time_part) >= 6 else 0,
                tzinfo=dt.timezone.utc if is_utc else (resolve_tzid(tzid) or local_tz),
            )
            return parsed.astimezone(local_tz) if convert else parsed
    except Exception:
        return None
    return None


def parse_ics_events(
    ics_text: str,
    window_start: dt.datetime,
    window_end: dt.datetime,
) -> list[dict[str, Any]]:
    local_tz = window_start.tzinfo or dt.timezone.utc
    lines = unfold_ics_lines(ics_text)
    blocks: list[tuple[dict[str, str], dict[str, str], list[str]]] = []
    in_event = False
    sub_depth = 0
    props: dict[str, str] = {}
    prop_params: dict[str, str] = {}
    exdate_lines: list[str] = []

    for line in lines:
        upper = line.strip().upper()
        if not in_event:
            if upper == "BEGIN:VEVENT":
                in_event = True
                sub_depth = 0
                props = {}
                prop_params = {}
                exdate_lines = []
            continue

        if upper.startswith("BEGIN:"):
            sub_depth += 1
            continue
        if upper == "END:VEVENT" and sub_depth == 0:
            in_event = False
            blocks.append((props, prop_params, exdate_lines))
            continue
        if upper.startswith("END:"):
            sub_depth = max(0, sub_depth - 1)
            continue
        if sub_depth > 0:
            continue

        if ":" in line:
            key_part, val_part = line.split(":", 1)
            base_key = key_part.split(";", 1)[0].strip().upper()
            if base_key == "EXDATE":
                exdate_lines.append(line)
            else:
                props[base_key] = val_part
                prop_params[base_key] = key_part

    # A VEVENT with RECURRENCE-ID replaces one occurrence of the series with
    # the same UID (a moved or cancelled meeting). Drop that occurrence from
    # the series; the replacement VEVENT shows on its own.
    overridden: dict[str, set[int]] = {}
    for b_props, b_params, _ in blocks:
        raw_rid = b_props.get("RECURRENCE-ID", "").strip()
        if not raw_rid:
            continue
        rid = parse_ics_datetime(raw_rid, local_tz, tzid_from_params(b_params.get("RECURRENCE-ID", "")))
        if rid:
            overridden.setdefault(b_props.get("UID", ""), set()).add(int(rid.timestamp()))

    events: list[dict[str, Any]] = []
    for b_props, b_params, b_exdates in blocks:
        skip = set() if b_props.get("RECURRENCE-ID") else overridden.get(b_props.get("UID", ""), set())
        try:
            events.extend(build_event_from_props(b_props, b_params, b_exdates, window_start, window_end, local_tz, skip))
        except Exception:
            continue
    return events


def build_event_from_props(
    props: dict[str, str],
    prop_params: dict[str, str],
    exdate_lines: list[str],
    window_start: dt.datetime,
    window_end: dt.datetime,
    local_tz: dt.tzinfo,
    overridden: set[int] | None = None,
) -> list[dict[str, Any]]:
    raw_dtstart = props.get("DTSTART", "").strip()
    if not raw_dtstart:
        return []

    dtstart_key_part = prop_params.get("DTSTART", "")
    is_all_day = (
        "VALUE=DATE" in dtstart_key_part.upper()
        or (len(raw_dtstart) == 8 and raw_dtstart.isdigit())
    )

    # Keep DTSTART in its own zone so repeats keep their wall-clock time
    # across DST changes; each occurrence is converted to local_tz below.
    dtstart = parse_ics_datetime(raw_dtstart, local_tz, tzid_from_params(dtstart_key_part), convert=False)
    if not dtstart:
        return []

    raw_dtend = props.get("DTEND", "").strip()
    dtend = (
        parse_ics_datetime(raw_dtend, local_tz, tzid_from_params(prop_params.get("DTEND", "")), convert=False)
        if raw_dtend
        else None
    )

    if dtend and dtend > dtstart:
        duration = dtend - dtstart
    else:
        parsed_dur = parse_ics_duration(props.get("DURATION", ""))
        if parsed_dur is not None:
            duration = parsed_dur
        else:
            duration = dt.timedelta(days=1) if is_all_day else dt.timedelta(minutes=30)

    summary = unescape_ics_text(props.get("SUMMARY", "Untitled M365 Event"))
    location = unescape_ics_text(props.get("LOCATION", ""))
    description = unescape_ics_text(props.get("DESCRIPTION", ""))
    uid = props.get("UID", f"m365-{int(dtstart.timestamp())}")

    raw_busy = props.get("X-MICROSOFT-CDO-BUSYSTATUS", "").upper().strip()
    if raw_busy in VALID_BUSY_STATUSES:
        busy_status = raw_busy
    elif props.get("TRANSP", "").upper().strip() == "TRANSPARENT":
        busy_status = "FREE"
    else:
        busy_status = "BUSY"

    teams_url = extract_meeting_url(description) or extract_meeting_url(location)
    if not teams_url and "teams" in location.lower():
        teams_url = "https://teams.microsoft.com/"

    organizer = parse_organizer(
        prop_params.get("ORGANIZER", ""),
        props.get("ORGANIZER", ""),
    )

    # Occurrences that a RECURRENCE-ID VEVENT replaces count as excluded.
    excluded_timestamps: set[int] = set(overridden or ())
    excluded_dates: set[str] = set()
    for exline in exdate_lines:
        if ":" not in exline:
            continue
        ex_k, ex_v = exline.split(":", 1)
        is_date_val = "VALUE=DATE" in ex_k.upper()
        for item in ex_v.split(","):
            part = item.strip()
            if not part:
                continue
            ex_dt = parse_ics_datetime(part, local_tz, tzid_from_params(ex_k))
            if ex_dt:
                excluded_timestamps.add(int(ex_dt.timestamp()))
                if is_date_val or (len(part) == 8 and part.isdigit()):
                    excluded_dates.add(ex_dt.strftime("%Y-%m-%d"))

    def is_excluded(occ: dt.datetime) -> bool:
        if int(occ.timestamp()) in excluded_timestamps:
            return True
        if occ.astimezone(local_tz).strftime("%Y-%m-%d") in excluded_dates:
            return True
        return False

    occurrences: list[dt.datetime] = [dtstart]
    rrule = props.get("RRULE", "").strip()
    if rrule:
        rrule_parts = {
            k.strip().upper(): v.strip()
            for item in rrule.split(";")
            if "=" in item
            for k, v in (item.split("=", 1),)
        }
        try:
            count = int(rrule_parts["COUNT"]) if "COUNT" in rrule_parts else None
        except ValueError:
            count = None
        raw_until = rrule_parts.get("UNTIL", "").strip()
        until_dt = parse_ics_datetime(raw_until, local_tz) if raw_until else None
        if until_dt and len(raw_until) == 8 and raw_until.isdigit():
            until_dt = until_dt.replace(hour=23, minute=59, second=59)
        effective_end = min(window_end, until_dt) if until_dt else window_end
        # Without COUNT we can fast-forward old series straight to near
        # window_start; with COUNT we must count strictly from DTSTART.
        skip_before = (window_start - duration).astimezone(dtstart.tzinfo) if count is None else None
        occurrences = []
        for n, occ in enumerate(rrule_dates(dtstart, rrule_parts, effective_end, window_start=skip_before), start=1):
            if count is not None and n > count:
                break
            if occ + duration < window_start:
                continue
            occurrences.append(occ)
            if len(occurrences) >= MAX_OCCURRENCES:
                break

    occurrences = [occ for occ in occurrences if not is_excluded(occ)]
    occurrences.sort()

    cancelled = props.get("STATUS", "").strip().upper() == "CANCELLED"

    results: list[dict[str, Any]] = []
    for occ_src in occurrences:
        occ_start = occ_src.astimezone(local_tz)
        occ_end = (occ_src + duration).astimezone(local_tz)
        if occ_end < window_start or occ_start > window_end:
            continue
        results.append(
            format_event_dict(
                uid=f"{uid}-{int(occ_start.timestamp())}",
                title=summary,
                start_dt=occ_start,
                end_dt=occ_end,
                location=location,
                teams_url=teams_url,
                status=busy_status,
                source="m365",
                is_all_day=is_all_day,
                organizer=organizer,
                description=description,
                details={"isCancelled": True} if cancelled else None,
            )
        )
    return results


def nth_weekday(year: int, month: int, weekday: int, n: int) -> dt.date | None:
    """The n-th `weekday` (0 = Monday) of a month; n < 0 counts from the end
    ("-1FR" is the last Friday). None if the month has no such day."""
    if n == 0:
        return None
    if n > 0:
        first = dt.date(year, month, 1)
        day = first + dt.timedelta(days=(weekday - first.weekday()) % 7 + 7 * (n - 1))
    else:
        nxt = dt.date(year + (month == 12), month % 12 + 1, 1)
        last = nxt - dt.timedelta(days=1)
        day = last - dt.timedelta(days=(last.weekday() - weekday) % 7 + 7 * (-n - 1))
    return day if day.month == month else None


def _all_weekdays_in_month(year: int, month: int, weekday: int) -> list[dt.date]:
    first = dt.date(year, month, 1)
    day = first + dt.timedelta(days=(weekday - first.weekday()) % 7)
    out: list[dt.date] = []
    while day.month == month:
        out.append(day)
        day += dt.timedelta(days=7)
    return out


def rrule_dates(
    dtstart: dt.datetime,
    rule: dict[str, str],
    end: dt.datetime,
    window_start: dt.datetime | None = None,
):
    """The starts of a recurring series in time order, from DTSTART (or near
    `window_start` when fast-forwarding without COUNT) up to `end`. Supports
    DAILY, WEEKLY (with BYDAY & WKST), MONTHLY and YEARLY."""
    freq = rule.get("FREQ", "").upper()
    try:
        interval = max(1, int(rule.get("INTERVAL", 1)))
    except ValueError:
        interval = 1
    target_wds = sorted(
        {
            WEEKDAYS[d.strip()[-2:].upper()]
            for d in rule.get("BYDAY", "").split(",")
            if d.strip()[-2:].upper() in WEEKDAYS
        }
    )

    if dtstart > end:
        return
    skip_before = window_start.astimezone(dtstart.tzinfo) if (window_start is not None and dtstart.tzinfo) else window_start
    fast_forward = skip_before is not None and skip_before > dtstart

    if not fast_forward:
        yield dtstart

    if freq == "WEEKLY" and target_wds:
        wkst = WEEKDAYS.get(rule.get("WKST", "MO").strip().upper(), 0)
        days_since_wkst = (dtstart.weekday() - wkst) % 7
        week_anchor = dtstart.date() - dt.timedelta(days=days_since_wkst)
        day_offsets = sorted((wd - wkst) % 7 for wd in target_wds)

        w_start = 0
        if fast_forward and skip_before is not None:
            delta_days = (skip_before.date() - week_anchor).days
            w_start = max(0, (delta_days // (7 * interval)) - 1)

        for step_idx in range(MAX_RRULE_STEPS):
            w = w_start + step_idx
            week_start = week_anchor + dt.timedelta(weeks=w * interval)
            for offset in day_offsets:
                cand = dt.datetime.combine(
                    week_start + dt.timedelta(days=offset), dtstart.time()
                ).replace(tzinfo=dtstart.tzinfo)
                if cand <= dtstart:
                    continue
                if cand > end:
                    return
                yield cand
    elif freq in ("WEEKLY", "DAILY"):
        step_days = 7 * interval if freq == "WEEKLY" else interval
        step = dt.timedelta(days=step_days)
        cur = dtstart
        if fast_forward and skip_before is not None:
            delta_days = (skip_before.date() - dtstart.date()).days
            jump_steps = max(0, (delta_days // step_days) - 1)
            if jump_steps > 0:
                cur = dt.datetime.combine(
                    dtstart.date() + dt.timedelta(days=jump_steps * step_days),
                    dtstart.time(),
                ).replace(tzinfo=dtstart.tzinfo)
        for _ in range(MAX_RRULE_STEPS):
            cur = dt.datetime.combine(cur.date() + step, dtstart.time()).replace(tzinfo=dtstart.tzinfo)
            if cur > end:
                return
            if freq == "WEEKLY" or not target_wds or cur.weekday() in target_wds:
                yield cur
    elif freq in ("MONTHLY", "YEARLY"):
        for cand in monthly_dates(dtstart, rule, freq, interval, end, window_start=skip_before if fast_forward else None):
            if cand > dtstart:
                yield cand


def monthly_dates(
    dtstart: dt.datetime,
    rule: dict[str, str],
    freq: str,
    interval: int,
    end: dt.datetime,
    window_start: dt.datetime | None = None,
):
    """FREQ=MONTHLY (BYMONTH, BYMONTHDAY, BYDAY, BYSETPOS) and FREQ=YEARLY,
    in time order up to `end`."""
    step = interval * (12 if freq == "YEARLY" else 1)

    months = sorted(
        {
            int(m.strip())
            for m in rule.get("BYMONTH", "").split(",")
            if m.strip().isdigit() and 1 <= int(m.strip()) <= 12
        }
    )
    monthdays: list[int] = []
    for raw_md in rule.get("BYMONTHDAY", "").split(","):
        s = raw_md.strip()
        if s and s.lstrip("+-").isdigit():
            val = int(s)
            if val != 0:
                monthdays.append(val)

    bysetpos: list[int] = []
    for raw_pos in rule.get("BYSETPOS", "").split(","):
        s = raw_pos.strip()
        if s and s.lstrip("+-").isdigit():
            val = int(s)
            if val != 0:
                bysetpos.append(val)

    bydays: list[tuple[int | None, int]] = []
    for item in rule.get("BYDAY", "").split(","):
        item = item.strip().upper()
        m = re.match(r"^([+-]?\d+)?(MO|TU|WE|TH|FR|SA|SU)$", item)
        if m:
            pos = int(m.group(1)) if m.group(1) else None
            if pos == 0:
                continue
            bydays.append((pos, WEEKDAYS[m.group(2)]))

    year, month = dtstart.year, dtstart.month
    if window_start is not None and window_start > dtstart:
        months_diff = (window_start.year - year) * 12 + (window_start.month - month)
        jump_steps = max(0, (months_diff // step) - 1)
        if jump_steps > 0:
            total_months = year * 12 + (month - 1) + jump_steps * step
            year, month_zero = divmod(total_months, 12)
            month = month_zero + 1

    for _ in range(MAX_RRULE_STEPS):
        if dt.datetime(year, month, 1, tzinfo=dtstart.tzinfo) > end:
            return

        if freq == "YEARLY":
            target_months = months if months else [month]
        else:
            target_months = [month] if (not months or month in months) else []

        for mon in target_months:
            dates: list[dt.date] = []
            last_day = (dt.date(year + (mon == 12), mon % 12 + 1, 1) - dt.timedelta(days=1)).day
            if bydays:
                for pos, wd in bydays:
                    if pos is not None:
                        d = nth_weekday(year, mon, wd, pos)
                        if d is not None:
                            dates.append(d)
                    else:
                        dates.extend(_all_weekdays_in_month(year, mon, wd))
                if monthdays:
                    allowed_days = {
                        md if md > 0 else last_day + md + 1
                        for md in monthdays
                    }
                    dates = [d for d in dates if d.day in allowed_days]
            else:
                for md in monthdays or [dtstart.day]:
                    day = md if md > 0 else last_day + md + 1
                    if 1 <= day <= last_day:
                        dates.append(dt.date(year, mon, day))

            ordered = sorted(set(dates))
            if bysetpos and ordered:
                n_ord = len(ordered)
                selected: list[dt.date] = []
                for p in bysetpos:
                    idx = p - 1 if p > 0 else n_ord + p
                    if 0 <= idx < n_ord:
                        selected.append(ordered[idx])
                ordered = sorted(set(selected))

            for date in ordered:
                cand = dt.datetime.combine(date, dtstart.time()).replace(tzinfo=dtstart.tzinfo)
                if cand < dtstart:
                    continue
                if cand > end:
                    return
                yield cand

        month += step
        year += (month - 1) // 12
        month = (month - 1) % 12 + 1


def format_clock(value: dt.datetime) -> str:
    """Locale-independent 12-hour clock without a leading zero, e.g. '9:05 AM'."""
    hour = value.hour % 12 or 12
    suffix = "AM" if value.hour < 12 else "PM"
    return f"{hour}:{value.minute:02d} {suffix}"


# ---------- HTML sanitizer & link validation ----------
#
# Bodies are represented as structured segment lists (`str | tuple[str, str]`,
# where `str` is plain text and `tuple[str, str]` is `(label, href)`), rather
# than in-band `\x00` sentinel tokens. This eliminates sentinel injection and
# ensures `<br>` conversion only ever applies to escaped plain-text segments.

_PLAIN_LINK_RE = re.compile(
    r"([^\n<>]*?)<((?:https?://|mailto:)[^>\s]+)>"  # Outlook text form: Label<url>
    r"|(https?://[^\s<>]+)"  # bare URL
)

Segment = str | tuple[str, str]


def host_matches(host: str, domain: str) -> bool:
    """True for `domain` itself or a subdomain ("www.google.com"), not for a
    look-alike that only ends with the same letters ("evilgoogle.com")."""
    return host == domain or host.endswith("." + domain)


def unwrap_redirect_url(url: str) -> str:
    """Return the real target of Google and Outlook Safe Links redirect URLs (up to 3 hops)."""
    cur = str(url or "").strip()
    for _ in range(3):
        try:
            parsed = urllib.parse.urlsplit(cur)
        except Exception:
            break
        host = (parsed.hostname or "").lower()
        query = urllib.parse.parse_qs(parsed.query)
        nxt = ""
        if host_matches(host, "google.com") and parsed.path == "/url" and query.get("q"):
            nxt = query["q"][0].strip()
        elif host_matches(host, "safelinks.protection.outlook.com") and query.get("url"):
            nxt = query["url"][0].strip()
        if not nxt or nxt == cur:
            break
        cur = nxt
    return cur


SAFE_LINK_SCHEMES = ("http://", "https://", "mailto:")


def is_safe_link(url: str) -> bool:
    """Only well-formed http(s) and mailto links become clickable. Control chars,
    whitespace, userinfo spoofing, file:, javascript:, and custom handlers are rejected."""
    cleaned = str(url or "").strip()
    if not cleaned or _CONTROL_OR_SPACE_RE.search(cleaned):
        return False
    try:
        parsed = urllib.parse.urlsplit(cleaned)
    except ValueError:
        return False
    scheme = parsed.scheme.lower()
    if scheme in ("http", "https"):
        if not parsed.netloc or not parsed.hostname:
            return False
        if parsed.username is not None or parsed.password is not None or "@" in parsed.netloc:
            return False
        return True
    if scheme == "mailto":
        return bool(parsed.path.strip())
    return False


def sanitize_https_url(url: str) -> str:
    """Validate an emitted teamsUrl or webLink (strict https://, no control chars/whitespace)."""
    cleaned = str(url or "").strip()
    if not cleaned or _CONTROL_OR_SPACE_RE.search(cleaned):
        return ""
    try:
        parsed = urllib.parse.urlsplit(cleaned)
    except ValueError:
        return ""
    if parsed.scheme.lower() != "https" or not parsed.netloc or not parsed.hostname:
        return ""
    if parsed.username is not None or parsed.password is not None or "@" in parsed.netloc:
        return ""
    return cleaned


def short_url_label(url: str, limit: int = 60) -> str:
    label = re.sub(r"^(https?://|mailto:)", "", url).rstrip("/")
    return label if len(label) <= limit else label[: limit - 1] + "\u2026"


def _normalize_link_segment(label: str, href: str) -> Segment | None:
    clean_label = re.sub(r"\s+", " ", str(label or "").replace("\x00", "")).strip()
    clean_href = str(href or "").replace("\x00", "").strip()
    # Some senders (for example Google Calendar) escape "&" twice in hrefs.
    for _ in range(3):
        if "&amp;" not in clean_href:
            break
        clean_href = html.unescape(clean_href).strip()
    clean_href = unwrap_redirect_url(clean_href)
    if not is_safe_link(clean_href):
        return clean_label or None
    return (clean_label or short_url_label(clean_href), clean_href)


class _BodyHtmlParser(HTMLParser):
    BLOCK = {"p", "div", "tr", "li", "ul", "ol", "table", "blockquote", "hr",
             "h1", "h2", "h3", "h4", "h5", "h6"}
    SKIP = {"style", "script", "head", "title", "noscript", "template", "svg", "iframe", "object"}

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.segments: list[Segment] = []
        self.skip = 0
        self.in_anchor = False
        self.href = ""
        self.label: list[str] = []

    def _flush_anchor(self) -> None:
        if not self.in_anchor:
            return
        href = self.href
        label = "".join(self.label)
        self.in_anchor = False
        self.href = ""
        self.label = []
        seg = _normalize_link_segment(label, href)
        if seg is not None:
            self.segments.append(seg)

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        tag = tag.lower()
        if tag in self.SKIP:
            self.skip += 1
            return
        if self.skip:
            return
        if tag == "br":
            self._emit("\n")
        elif tag == "a":
            if self.in_anchor:
                self._flush_anchor()
            self.in_anchor = True
            self.href = str(dict(attrs).get("href") or "").strip()
            self.label = []
        elif tag in self.BLOCK:
            self._block_break()

    def handle_endtag(self, tag: str) -> None:
        tag = tag.lower()
        if tag in self.SKIP:
            self.skip = max(0, self.skip - 1)
            return
        if self.skip:
            return
        if tag == "a":
            self._flush_anchor()
        elif tag in self.BLOCK:
            self._block_break()

    def handle_data(self, data: str) -> None:
        if self.skip:
            return
        text = re.sub(r"\s+", " ", data.replace("\x00", ""))
        if self.in_anchor:
            self.label.append(text)
        else:
            self._emit(text)

    def close(self) -> None:
        super().close()
        self._flush_anchor()

    def _block_break(self) -> None:
        # Adjacent block tags ("</p><div>") make one line break, not two.
        if self.in_anchor:
            self.label.append(" ")
            return
        for seg in reversed(self.segments):
            if isinstance(seg, tuple):
                self.segments.append("\n")
                return
            tail = seg.rstrip(" ")
            if tail:
                if not tail.endswith("\n"):
                    self.segments.append("\n")
                return

    def _emit(self, text: str) -> None:
        if self.in_anchor:
            self.label.append(" " if text == "\n" else text)
        else:
            self.segments.append(text)


def _segments_from_html(source: str) -> list[Segment]:
    clean_source = str(source or "").replace("\x00", "")
    parser = _BodyHtmlParser()
    try:
        parser.feed(clean_source)
        parser.close()
    except Exception:
        return [re.sub(r"<[^>]+>", " ", clean_source)]
    return parser.segments


def _segments_from_plain(text: str) -> list[Segment]:
    clean_text = str(text or "").replace("\x00", "")
    segments: list[Segment] = []
    pos = 0
    for match in _PLAIN_LINK_RE.finditer(clean_text):
        if match.start() > pos:
            segments.append(clean_text[pos : match.start()])
        if match.group(3):
            url = match.group(3)
            trail = ""
            while url and url[-1] in ".,;:!?)]'\"":
                trail = url[-1] + trail
                url = url[:-1]
            seg = _normalize_link_segment("", url)
            if seg is not None:
                segments.append(seg)
            if trail:
                segments.append(trail)
        else:
            before, url = match.group(1), match.group(2)
            # The label is the text just before "<url>". In a long sentence,
            # link only the words after the last punctuation mark.
            prefix, label = "", before
            split = re.search(r"^(.*[.:;!?,)]\s+)(\S.*)$", before)
            if len(before.strip()) > 60 and split:
                prefix, label = split.group(1), split.group(2)
            lead = label[: len(label) - len(label.lstrip())]
            if prefix + lead:
                segments.append(prefix + lead)
            seg = _normalize_link_segment(label.strip(), url)
            if seg is not None:
                segments.append(seg)
        pos = match.end()
    if pos < len(clean_text):
        segments.append(clean_text[pos:])
    return segments


def _tidy_segments(segments: list[Segment], limit: int) -> list[Segment]:
    # Merge adjacent plain-text segments and normalize whitespace within each.
    merged: list[Segment] = []
    for seg in segments:
        if isinstance(seg, str):
            s = seg.replace("\x00", "")
            if merged and isinstance(merged[-1], str):
                merged[-1] += s
            else:
                merged.append(s)
        else:
            merged.append(seg)

    cleaned: list[Segment] = []
    for seg in merged:
        if isinstance(seg, str):
            s = seg.replace("\r\n", "\n").replace("\r", "\n").replace("\xa0", " ")
            s = re.sub(r"[ \t]+", " ", s)
            s = re.sub(r" *\n *", "\n", s)
            s = re.sub(r"\n{3,}", "\n\n", s)
            if s:
                cleaned.append(s)
        else:
            cleaned.append(seg)

    while cleaned and isinstance(cleaned[0], str):
        trimmed = cleaned[0].lstrip()
        if trimmed:
            cleaned[0] = trimmed
            break
        cleaned.pop(0)
    while cleaned and isinstance(cleaned[-1], str):
        trimmed = cleaned[-1].rstrip()
        if trimmed:
            cleaned[-1] = trimmed
            break
        cleaned.pop()

    # Enforce visible character limit without cutting inside an HTML tag.
    total_len = sum(len(s) if isinstance(s, str) else len(s[0]) for s in cleaned)
    if total_len <= limit:
        return cleaned

    budget = max(0, limit - 1)
    out: list[Segment] = []
    for seg in cleaned:
        if isinstance(seg, str):
            if len(seg) <= budget:
                out.append(seg)
                budget -= len(seg)
            else:
                piece = seg[:budget].rstrip()
                if piece:
                    out.append(piece)
                break
        else:
            label, href = seg
            if len(label) <= budget:
                out.append(seg)
                budget -= len(label)
            else:
                break
    while out and isinstance(out[-1], str):
        trimmed = out[-1].rstrip()
        if trimmed:
            out[-1] = trimmed
            break
        out.pop()
    out.append("\u2026")
    return out


def _render_segments(segments: list[Segment], limit: int = 6000) -> tuple[str, str, list[tuple[str, str]]]:
    tidy = _tidy_segments(segments, limit)
    plain_parts: list[str] = []
    rich_parts: list[str] = []
    links: list[tuple[str, str]] = []
    for seg in tidy:
        if isinstance(seg, str):
            plain_parts.append(seg)
            rich_parts.append(html.escape(seg).replace("\n", "<br>"))
        else:
            label, href = seg
            links.append(seg)
            plain_parts.append(label)
            rich_parts.append(f'<a href="{html.escape(href, quote=True)}">{html.escape(label)}</a>')
    return "".join(plain_parts), "".join(rich_parts), links


def body_from_source(text: str, is_html: bool = False, limit: int = 6000) -> tuple[str, str]:
    segments = _segments_from_html(text) if is_html else _segments_from_plain(text)
    plain, rich, _ = _render_segments(segments, limit)
    return plain, rich


def summarize_description(text: str, limit: int = 240) -> str:
    """Collapse an event body into a short single-paragraph preview.

    Teams invites append a long block of join instructions after a row of
    underscores; drop it so the preview shows what the organizer wrote.
    """
    body = re.split(r"_{8,}", str(text or ""), maxsplit=1)[0]
    body = re.sub(r"\s+", " ", body).strip()
    if len(body) > limit:
        body = body[: limit - 1].rstrip() + "\u2026"
    return body


def format_event_dict(
    uid: str,
    title: str,
    start_dt: dt.datetime,
    end_dt: dt.datetime,
    location: str = "",
    teams_url: str = "",
    status: str = "BUSY",
    source: str = "m365",
    is_all_day: bool = False,
    organizer: str = "",
    web_link: str = "",
    description: str = "",
    details: dict[str, Any] | None = None,
) -> dict[str, Any]:
    extra = details or {}
    html_source = str(extra.get("bodyHtmlSource") or "")
    if html_source:
        segments = _segments_from_html(html_source)
    else:
        segments = _segments_from_plain(str(extra.get("body") or description or ""))
    body_plain, body_rich, body_links = _render_segments(segments, limit=6000)
    _, location_rich = body_from_source(location, limit=500) if "://" in location else ("", "")
    preview_source = body_from_source(description, limit=2000)[0] if description else body_plain

    clean_teams_url = sanitize_https_url(teams_url)
    if not clean_teams_url:
        # Invites from other calendars (Google, Zoom, Teams) may carry the join
        # link only inside the body links; search all MEETING_URL_PATTERNS.
        for _, href in body_links:
            found = extract_meeting_url(href)
            if found:
                clean_teams_url = sanitize_https_url(found)
                if clean_teams_url:
                    break
    clean_web_link = sanitize_https_url(web_link)

    return {
        "id": uid,
        "title": title,
        "startMs": int(start_dt.timestamp() * 1000),
        "endMs": int(end_dt.timestamp() * 1000),
        "startText": "All Day" if is_all_day else format_clock(start_dt),
        "endText": "All Day" if is_all_day else format_clock(end_dt),
        "dateKey": start_dt.strftime("%Y-%m-%d"),
        "location": location,
        "teamsUrl": clean_teams_url,
        "meetingUrl": clean_teams_url,
        "status": status,
        "source": source,
        "isAllDay": is_all_day,
        "organizer": organizer,
        "webLink": clean_web_link,
        "description": summarize_description(preview_source),
        # Full details for the event popup. bodyHtml and locationHtml are
        # small rich-text strings with <a> links (Qt StyledText).
        "body": body_plain,
        "bodyHtml": body_rich,
        "locationHtml": location_rich,
        "organizerEmail": str(extra.get("organizerEmail") or ""),
        "attendees": list(extra.get("attendees") or []),
        "categories": list(extra.get("categories") or []),
        "importance": str(extra.get("importance") or ""),
        "response": str(extra.get("response") or ""),
        "isCancelled": bool(extra.get("isCancelled", False)),
        "isRecurring": bool(extra.get("isRecurring", False)),
    }


# ---------- local events & omaoutlook calendar.json ----------

def load_local_events(
    local_tz: dt.tzinfo,
    window_start: dt.datetime,
    window_end: dt.datetime,
) -> list[dict[str, Any]]:
    events_file = state_dir() / "events.json"
    raw = read_json_safe(events_file)
    items = raw.get("events", [])
    if not isinstance(items, list):
        return []
    out: list[dict[str, Any]] = []
    for idx, item in enumerate(items):
        if not isinstance(item, dict):
            continue
        try:
            start_ms = int(item.get("startMs", 0))
            end_ms = int(item.get("endMs", start_ms + 1800000))
            start_dt = dt.datetime.fromtimestamp(start_ms / 1000.0, tz=local_tz)
            end_dt = dt.datetime.fromtimestamp(end_ms / 1000.0, tz=local_tz)
            if end_dt < window_start or start_dt > window_end:
                continue
            is_all_day = bool(item.get("isAllDay", False))
            teams_url = str(item.get("teamsUrl") or item.get("meetingUrl") or "")
            out.append(
                format_event_dict(
                    uid=str(item.get("id") or f"local-{idx}"),
                    title=str(item.get("title") or "Reminder"),
                    start_dt=start_dt,
                    end_dt=end_dt,
                    location=str(item.get("location") or ""),
                    teams_url=teams_url,
                    status=str(item.get("status") or "REMINDER"),
                    source=str(item.get("source") or "local"),
                    is_all_day=is_all_day,
                    organizer=str(item.get("organizer") or ""),
                )
            )
        except Exception:
            continue
    return out


def add_local_event(
    title: str,
    offset_minutes: int,
    duration_minutes: int,
    teams_url: str = "",
) -> dict[str, Any]:
    now = dt.datetime.now().astimezone()
    start_dt = now + dt.timedelta(minutes=offset_minutes)
    if offset_minutes >= 15:
        minute_bucket = (start_dt.minute // 5) * 5
        start_dt = start_dt.replace(minute=minute_bucket, second=0, microsecond=0)
    end_dt = start_dt + dt.timedelta(minutes=max(5, duration_minutes))

    clean_title = title.strip() or "Surface Quick Reminder"

    # Also attempt to create directly on Microsoft 365 if connected
    remote_ev = create_m365_remote_event(clean_title, start_dt, end_dt)
    if remote_ev:
        return remote_ev

    events_file = private_dir(state_dir()) / "events.json"
    ev = format_event_dict(
        uid=f"local-{int(now.timestamp() * 1000)}-{uuid.uuid4().hex[:8]}",
        title=clean_title,
        start_dt=start_dt,
        end_dt=end_dt,
        location="Surface Panel",
        teams_url=teams_url,
        status="REMINDER",
        source="local",
    )
    with _local_events_lock(events_file):
        raw = read_json_safe(events_file)
        items = raw.get("events", [])
        if not isinstance(items, list):
            items = []
        items.append(ev)
        write_private(events_file, json.dumps({"events": items}, indent=2) + "\n")
    return ev


def delete_local_event(event_id: str) -> bool:
    target = str(event_id).strip()
    if not target:
        return False
    events_file = state_dir() / "events.json"
    if not events_file.is_file():
        return False
    with _local_events_lock(events_file):
        raw = read_json_safe(events_file)
        items = raw.get("events", [])
        if not isinstance(items, list):
            return False
        new_items = [it for it in items if not isinstance(it, dict) or str(it.get("id") or "") != target]
        if len(new_items) != len(items):
            write_private(events_file, json.dumps({"events": new_items}, indent=2) + "\n")
            return True
    return False


def load_omaoutlook_calendar(
    local_tz: dt.tzinfo,
    window_start: dt.datetime,
    window_end: dt.datetime,
) -> list[dict[str, Any]]:
    cal_file = runtime_dir() / "omaoutlook" / "calendar.json"
    raw = read_json_any(cal_file)
    if not raw:
        return []

    if isinstance(raw, list):
        items = raw
    elif isinstance(raw, dict):
        items = raw.get("events") or raw.get("value") or []
    else:
        return []

    if not isinstance(items, list):
        return []

    out: list[dict[str, Any]] = []
    for idx, item in enumerate(items):
        if not isinstance(item, dict):
            continue
        try:
            uid = str(item.get("id") or item.get("uid") or f"omaoutlook-{idx}")
            title = str(item.get("subject") or item.get("title") or item.get("summary") or "Untitled Event")
            is_all_day = bool(item.get("isAllDay", False))

            start_dt: dt.datetime | None = None
            end_dt: dt.datetime | None = None

            if "startMs" in item:
                start_ms = int(item["startMs"])
                start_dt = dt.datetime.fromtimestamp(start_ms / 1000.0, tz=local_tz)
                end_ms = int(item.get("endMs", start_ms + 1800000))
                end_dt = dt.datetime.fromtimestamp(end_ms / 1000.0, tz=local_tz)
            else:
                raw_start = item.get("start")
                raw_end = item.get("end")
                start_str = (
                    raw_start.get("dateTime", "") if isinstance(raw_start, dict) else str(raw_start or "")
                )
                end_str = (
                    raw_end.get("dateTime", "") if isinstance(raw_end, dict) else str(raw_end or "")
                )
                if start_str:
                    try:
                        parsed = dt.datetime.fromisoformat(start_str.replace("Z", "+00:00"))
                        if parsed.tzinfo is None:
                            parsed = parsed.replace(tzinfo=local_tz)
                        start_dt = parsed.astimezone(local_tz)
                    except Exception:
                        start_dt = parse_ics_datetime(start_str, local_tz)
                if end_str:
                    try:
                        parsed = dt.datetime.fromisoformat(end_str.replace("Z", "+00:00"))
                        if parsed.tzinfo is None:
                            parsed = parsed.replace(tzinfo=local_tz)
                        end_dt = parsed.astimezone(local_tz)
                    except Exception:
                        end_dt = parse_ics_datetime(end_str, local_tz)

            if not start_dt:
                continue
            if not end_dt or end_dt <= start_dt:
                end_dt = start_dt + (dt.timedelta(days=1) if is_all_day else dt.timedelta(minutes=30))

            if end_dt < window_start or start_dt > window_end:
                continue

            loc_val = item.get("location")
            if isinstance(loc_val, dict):
                location = str(loc_val.get("displayName", "") or "")
            else:
                location = str(loc_val or "")

            raw_status = str(item.get("status") or item.get("showAs") or "BUSY").upper()
            status = raw_status if raw_status in VALID_BUSY_STATUSES else "BUSY"

            teams_url = str(
                item.get("teamsUrl")
                or item.get("joinUrl")
                or item.get("onlineMeetingUrl")
                or (item.get("onlineMeeting", {}).get("joinUrl") if isinstance(item.get("onlineMeeting"), dict) else "")
                or ""
            )
            if not teams_url:
                teams_url = extract_meeting_url(str(item.get("bodyPreview") or item.get("description") or location))

            org_val = item.get("organizer")
            if isinstance(org_val, dict):
                email_dict = org_val.get("emailAddress", {}) if isinstance(org_val.get("emailAddress"), dict) else {}
                organizer = str(email_dict.get("name") or email_dict.get("address") or org_val.get("name") or "")
            else:
                organizer = str(org_val or "")

            out.append(
                format_event_dict(
                    uid=uid,
                    title=title,
                    start_dt=start_dt,
                    end_dt=end_dt,
                    location=location,
                    teams_url=teams_url,
                    status=status,
                    source="omaoutlook",
                    is_all_day=is_all_day,
                    organizer=organizer,
                    web_link=str(item.get("webLink") or item.get("WebLink") or ""),
                    description=str(item.get("bodyPreview") or item.get("description") or ""),
                )
            )
        except Exception:
            continue
    return out


# ---------- ICS fetch & aggregation ----------

def paste_ics_from_clipboard() -> bool:
    """Reads wl-paste clipboard, validates ICS URL, and persists to m365.json."""
    try:
        proc = subprocess.run(
            ["wl-paste", "-n"],
            capture_output=True,
            text=True,
            timeout=2,
            check=False,
        )
        if proc.returncode != 0:
            return False
        raw_text = proc.stdout.strip()
    except Exception:
        return False

    _, err = validate_ics_url(raw_text, allow_empty=False)
    if err:
        return False

    cfg_file = config_dir() / "m365.json"
    cfg = read_json_safe(cfg_file)
    cfg["icsUrl"] = raw_text
    write_private(cfg_file, json.dumps(cfg, indent=2) + "\n")
    return True


def fetch_ics_text(ics_url: str) -> tuple[str, str]:
    cached_ics = private_dir(cache_dir()) / "m365.ics"
    # The hash of the URL that the cache came from. A cache from another URL
    # (or with no URL set) is not used: removed meetings would stay.
    cached_key = cached_ics.with_suffix(".ics.key")

    if not str(ics_url or "").strip():
        # The feed was removed: drop its cache, so its events go away.
        for stale in (cached_ics, cached_key):
            try:
                stale.unlink()
            except OSError:
                pass
        return "", "unconfigured"

    url, err = validate_ics_url(ics_url, allow_empty=False)
    if err:
        return "", f"error: {err}"

    key = hashlib.sha256(url.encode("utf-8")).hexdigest()
    try:
        cache_ok = bool(key) and cached_ics.is_file() and cached_key.read_text(encoding="utf-8").strip() == key
    except OSError:
        cache_ok = False

    try:
        # Resolve DNS and enforce public-IP-only when making real network calls.
        _validate_ics_remote_target(url, resolve_dns=(urllib.request.urlopen is _ORIG_URLOPEN))
        req = urllib.request.Request(
            url,
            headers={"User-Agent": "OmarchySurfaceControlPanel/0.1"},
        )
        deadline = time.monotonic() + ICS_HTTP_TIMEOUT
        with _open_url(req, _SAFE_ICS_OPENER, timeout=ICS_HTTP_TIMEOUT) as resp:
            raw = _read_bounded(resp, MAX_ICS_BYTES, deadline)
            body = raw.decode("utf-8", errors="replace")
            if "BEGIN:VCALENDAR" in body:
                write_private(cached_ics, body)
                write_private(cached_key, key + "\n")
                return body, "live"
    except Exception as exc:
        if cache_ok:
            return cached_ics.read_text(encoding="utf-8", errors="replace"), f"cached ({exc})"
        return "", f"error: {exc}"

    if cache_ok:
        return cached_ics.read_text(encoding="utf-8", errors="replace"), "cached"
    return "", "error: the ICS URL did not return a calendar"


def state_rank(state: str) -> int:
    s = state.lower()
    return 3 if s.startswith("live") else 2 if s.startswith("cached") else 1 if s.startswith("error") else 0


def combine_sync_states(ics_state: str, m365_state: str) -> str:
    """One state for the header from the two sources. The better source sets
    it (live > cached > error), so a failed ICS feed does not hide a live
    M365 sync; a problem with the other source is added in brackets."""
    if not m365_state or ics_state == "unconfigured":
        return m365_state or ics_state
    best, other = (ics_state, m365_state) if state_rank(ics_state) >= state_rank(m365_state) else (m365_state, ics_state)
    if state_rank(other) < 3:
        return f"{best} [other source: {other}]"
    return best


def resolve_configured_ics_url(cli_url: str) -> str:
    if cli_url and cli_url.strip():
        return cli_url.strip()
    env_url = os.environ.get("M365_ICS_URL", "").strip()
    if env_url:
        return env_url
    cfg = read_json_safe(config_dir() / "m365.json")
    return str(cfg.get("icsUrl", "") or "").strip()


_sync_pool_lock = threading.Lock()
_sync_pool: concurrent.futures.ThreadPoolExecutor | None = None


def _get_sync_pool() -> concurrent.futures.ThreadPoolExecutor:
    global _sync_pool
    with _sync_pool_lock:
        if _sync_pool is None:
            _sync_pool = concurrent.futures.ThreadPoolExecutor(max_workers=1)
            atexit.register(_shutdown_sync_pool)
        return _sync_pool


def _shutdown_sync_pool() -> None:
    global _sync_pool
    with _sync_pool_lock:
        pool = _sync_pool
        _sync_pool = None
    if pool is not None:
        pool.shutdown(wait=False)


def collect_payload(ics_url: str = "", days_back: int = 120, days_ahead: int = 120) -> dict[str, Any]:
    if hasattr(time, "tzset"):
        time.tzset()
    now = dt.datetime.now().astimezone()
    local_tz = now.tzinfo or dt.timezone.utc
    window_start = (now - dt.timedelta(days=days_back)).replace(hour=0, minute=0, second=0, microsecond=0)
    window_end = (now + dt.timedelta(days=days_ahead)).replace(hour=23, minute=59, second=59, microsecond=0)

    effective_url = resolve_configured_ics_url(ics_url)
    # The ICS download runs concurrently with the M365 requests on a reused worker.
    pool = _get_sync_pool()
    ics_job = pool.submit(fetch_ics_text, effective_url)
    m365_events, m365_state = fetch_omaoutlook_m365_events(local_tz, window_start, window_end)
    ics_text, ics_state = ics_job.result()

    events: list[dict[str, Any]] = []
    seen_ids: set[str] = set()
    # (title, start) -> the source that added it first.
    seen_keys: dict[tuple[str, int], str] = {}

    def add_unique(ev_list: list[dict[str, Any]], origin: str) -> None:
        for ev in ev_list:
            eid = ev.get("id")
            ekey = (ev.get("title", ""), ev.get("startMs", 0))
            if eid and eid in seen_ids:
                continue
            # The same meeting from two sources (the live API and the ICS
            # feed have different ids) shows once. Two meetings with the same
            # title and start in one source are both real, so both stay.
            if ekey in seen_keys and seen_keys[ekey] != origin:
                continue
            if eid:
                seen_ids.add(eid)
            seen_keys.setdefault(ekey, origin)
            events.append(ev)

    ics_events = parse_ics_events(ics_text, window_start, window_end) if ics_text else []

    # Rank live sources ahead of cached sources during deduplication; on a tie,
    # M365 goes first because it carries WebLink, attendees, and HTML bodies.
    if state_rank(ics_state) > state_rank(m365_state):
        if ics_events:
            add_unique(ics_events, "ics")
        if m365_events:
            add_unique(m365_events, "m365")
    else:
        if m365_events:
            add_unique(m365_events, "m365")
        if ics_events:
            add_unique(ics_events, "ics")

    sync_state = combine_sync_states(ics_state, m365_state)

    add_unique(load_omaoutlook_calendar(local_tz, window_start, window_end), "omaoutlook")
    add_unique(load_local_events(local_tz, window_start, window_end), "local")
    events.sort(key=lambda e: (e["startMs"], e["endMs"]))

    outlook = read_omaoutlook_status()
    return {
        "updatedMs": int(now.timestamp() * 1000),
        "todayKey": now.strftime("%Y-%m-%d"),
        "syncState": sync_state,
        "icsState": ics_state,
        "m365State": m365_state,
        "icsConfigured": bool(effective_url) or bool(m365_state),
        "outlook": outlook,
        "events": events,
    }


def serve(stdin: Any = None, stdout: Any = None) -> int:
    """--serve: keep running and answer one JSON request on each stdin line,
    so a sync does not start Python and read the Omaoutlook storage again.

        {"cmd": "sync", "icsUrl": "..."}              -> the payload
        {"cmd": "delete", "id": "...", "icsUrl": "..."} -> delete, then the payload

    Each answer is one JSON line: the payload, or {"error": "..."}. The ICS
    URL comes on stdin, which (unlike the command line) other users cannot
    read. The script ends when stdin closes."""
    stdin = stdin or sys.stdin
    stdout = stdout or sys.stdout
    for line in stdin:
        line = line.strip()
        if not line:
            continue
        try:
            request = json.loads(line)
            if not isinstance(request, dict):
                raise ValueError("a request must be a JSON object")
            cmd = request.get("cmd")
            if cmd == "delete":
                delete_local_event(str(request.get("id") or ""))
            elif cmd != "sync":
                raise ValueError(f"unknown cmd {cmd!r}")
            answer = collect_payload(ics_url=str(request.get("icsUrl") or ""))
        except Exception as exc:
            answer = {"error": f"{type(exc).__name__}: {exc}"}
        try:
            stdout.write(json.dumps(answer) + "\n")
            stdout.flush()
        except BrokenPipeError:
            return 0
    return 0


def main(argv: list[str] | None = None) -> int:
    tighten_private_files()
    parser = argparse.ArgumentParser(description="M365 Calendar & Omaoutlook bridge")
    parser.add_argument("--ics-url", default="", help="Microsoft 365 Published ICS URL")
    parser.add_argument(
        "--set-ics-url",
        default=None,
        help="Persist Microsoft 365 ICS URL to ~/.config/omarchy/surface-panel/m365.json",
    )
    parser.add_argument(
        "--paste-ics-from-clipboard",
        action="store_true",
        help="Read wl-paste and persist M365 ICS URL if valid",
    )
    parser.add_argument(
        "--delete-local-id",
        default="",
        help="Delete a local reminder/event by ID",
    )
    parser.add_argument("--add-title", default="", help="Add a local event/reminder with title")
    parser.add_argument("--add-offset-min", type=int, default=30, help="Start offset in minutes from now")
    parser.add_argument("--add-duration-min", type=int, default=30, help="Duration in minutes")
    parser.add_argument("--add-teams-url", default="", help="Optional Teams URL for the event")
    parser.add_argument("--serve", action="store_true", help="Answer JSON requests on stdin (see serve())")
    args = parser.parse_args(argv)

    if args.serve:
        return serve()

    if args.paste_ics_from_clipboard:
        paste_ics_from_clipboard()

    if args.set_ics_url is not None:
        _, err = validate_ics_url(args.set_ics_url, allow_empty=True)
        if err:
            sys.stderr.write(f"error: {err}\n")
            return 1
        cfg_file = config_dir() / "m365.json"
        cfg = read_json_safe(cfg_file)
        cfg["icsUrl"] = args.set_ics_url.strip()
        write_private(cfg_file, json.dumps(cfg, indent=2) + "\n")

    if args.delete_local_id:
        delete_local_event(args.delete_local_id)

    if args.add_title:
        add_local_event(
            title=args.add_title,
            offset_minutes=args.add_offset_min,
            duration_minutes=args.add_duration_min,
            teams_url=args.add_teams_url,
        )

    payload = collect_payload(ics_url=args.ics_url)
    try:
        sys.stdout.write(json.dumps(payload) + "\n")
        sys.stdout.flush()
    except BrokenPipeError:
        return 0
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
