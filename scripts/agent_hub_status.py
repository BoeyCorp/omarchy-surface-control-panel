#!/usr/bin/env python3
"""Agent Hub overview for the Surface Control Panel.

Reads the cache that the boeycorp.agent-hub plugin keeps current
(~/.cache/agent-hub/hub_scanner_cache.json), adds the AI agents that are
running now (from /proc), and prints one JSON object for AgentHubBridge.qml.
"""

from __future__ import annotations

import datetime as dt
import json
import math
import os
import re
from pathlib import Path
from typing import Any

HUB_CACHE = Path.home() / ".cache" / "agent-hub" / "hub_scanner_cache.json"
PROVIDERS = [("claude", "Claude"), ("antigravity", "Gemini"), ("codex", "Codex")]
AGENT_ORDER = ["Claude", "Antigravity", "Codex"]

_DAYS = ("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")
_MONTHS = ("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")
_JS_RUNTIMES = {"node", "nodejs", "bun"}
_JS_VALUE_FLAGS = {"-e", "--eval", "-p", "--print", "-r", "--require", "--loader", "--import", "-C", "--conditions"}


def _js_script_token(argv: list[str]) -> str:
    """Return the script path token for a node/bun invocation, skipping runtime flags."""
    i = 1
    n = len(argv)
    while i < n:
        tok = argv[i]
        if not tok:
            i += 1
            continue
        if tok == "--":
            return argv[i + 1] if i + 1 < n else ""
        if tok in _JS_VALUE_FLAGS:
            i += 2
            continue
        if tok.startswith("-"):
            i += 1
            continue
        return tok
    return ""


def _path_has_segment(path_str: str, segment: str) -> bool:
    return any(part == segment for part in Path(path_str).parts)


def classify_process(argv: list[str]) -> str:
    """Return "Claude", "Antigravity", "Codex" or "" for one command line."""
    args = [a for a in argv if a]
    if not args:
        return ""
    prog = os.path.basename(args[0])
    if prog in ("claude", "claude-code"):
        return "Claude"
    if (
        prog in ("antigravity", "antigravity-acp", "agy_acp_server.real.par", "localharness_external")
        or _path_has_segment(args[0], "antigravity-acp")
    ):
        return "Antigravity"
    if prog == "codex":
        return "Codex"

    if prog in _JS_RUNTIMES:
        script = _js_script_token(args)
        if not script:
            return ""
        script_base = os.path.basename(script)
        if (
            script_base in ("claude", "claude.js", "claude-code")
            or _path_has_segment(script, "claude-code")
            or any(tok == "claude" or tok.startswith("claude ") for tok in args[1:])
        ):
            return "Claude"
        if (
            script_base in ("antigravity", "antigravity-acp", "antigravity.js")
            or _path_has_segment(script, "antigravity-acp")
        ):
            return "Antigravity"
        if script_base in ("codex", "codex.js") or _path_has_segment(script, "codex"):
            return "Codex"
    return ""


def running_agents(proc_root: Path = Path("/proc"), skip_pid: int | None = None) -> set[str]:
    found: set[str] = set()
    my_uid = os.getuid()
    for entry in proc_root.glob("[0-9]*"):
        if skip_pid is not None and entry.name == str(skip_pid):
            continue
        try:
            if entry.stat().st_uid != my_uid:
                continue
            raw = (entry / "cmdline").read_bytes().split(b"\x00")
        except OSError:
            continue
        name = classify_process([part.decode("utf-8", "ignore") for part in raw])
        if name:
            found.add(name)
    return found


def _format_12h(value: dt.datetime) -> str:
    """Locale-independent 12-hour clock without leading zero, e.g. '1:00 PM'."""
    hour = value.hour % 12 or 12
    suffix = "AM" if value.hour < 12 else "PM"
    return f"{hour}:{value.minute:02d} {suffix}"


def format_reset_time(iso_str: Any, now: dt.datetime | None = None) -> str:
    """'2026-10-21T04:00:00Z' -> 'Resets in 3h 20m - 12:00 PM' (local time).
    A reset a day or more away also shows the day, in Australian order:
    'Resets in 2d 2h - Thu 22 Oct, 2:00 PM'."""
    if not iso_str:
        return ""
    try:
        target = dt.datetime.fromisoformat(str(iso_str).replace("Z", "+00:00"))
    except ValueError:
        return ""
    if target.tzinfo is None:
        target = target.replace(tzinfo=dt.timezone.utc)
    now = now or dt.datetime.now(dt.timezone.utc)
    local = target.astimezone()
    exact = _format_12h(local)
    diff = (target - now).total_seconds()
    if diff <= 0:
        countdown = "Resets now"
    else:
        minutes = int(diff // 60)
        hours = minutes // 60
        days = hours // 24
        if days > 0:
            countdown = f"Resets in {days}d {hours % 24}h"
            exact = f"{_DAYS[local.weekday()]} {local.day} {_MONTHS[local.month - 1]}, {exact}"
        elif hours > 0:
            countdown = f"Resets in {hours}h {minutes % 60}m"
        else:
            countdown = f"Resets in {max(1, minutes)}m"
    return f"{countdown} - {exact}"


def num(value: Any, kind: type = int) -> Any:
    """A number from the cache: null, bool, non-finite, text, or junk becomes 0."""
    if value is None or isinstance(value, bool):
        return kind(0)
    try:
        if kind is int:
            f = float(value)
            return int(f) if math.isfinite(f) else 0
        f = kind(value)
        return f if math.isfinite(f) else kind(0)
    except (TypeError, ValueError, OverflowError):
        return kind(0)


def clamp_pct(value: Any) -> int:
    return max(0, min(100, num(value)))


def remaining_percent(bucket: Any) -> int:
    """remainingPercent, else remainingFraction * 100, else 100."""
    if not isinstance(bucket, dict):
        return 100
    remaining = bucket.get("remainingPercent")
    if remaining is None:
        fraction = bucket.get("remainingFraction")
        if fraction is None or isinstance(fraction, bool):
            return 100
        try:
            f = float(fraction)
        except (TypeError, ValueError):
            return 100
        if not math.isfinite(f):
            return 100
        return max(0, min(100, int(round(f * 100))))
    return clamp_pct(remaining)


def session_quota(groups: Any, match: Any, bucket_hint: str = "5h") -> int:
    """Remaining percent of the 5-hour (session) bucket of the matching group."""
    if not isinstance(groups, list):
        return 100
    hint = str(bucket_hint or "").strip().lower()
    hint_re = re.compile(rf"(?:^|[^a-z0-9]){re.escape(hint)}(?:$|[^a-z0-9])") if hint else None
    exact_left: int | None = None
    hint_left: int | None = None
    for group in groups:
        if not isinstance(group, dict):
            continue
        if not match(str(group.get("name") or "").lower()):
            continue
        buckets = group.get("buckets")
        if not isinstance(buckets, list):
            continue
        for bucket in buckets:
            if not isinstance(bucket, dict):
                continue
            window = str(bucket.get("window") or "").lower()
            if window in ("5h", "session"):
                exact_left = remaining_percent(bucket)
            elif hint_re and hint_re.search(str(bucket.get("id") or "").lower()):
                hint_left = remaining_percent(bucket)
    if exact_left is not None:
        return exact_left
    if hint_left is not None:
        return hint_left
    return 100


def is_claude_group(name: str) -> bool:
    return "claude" in name and "gpt" not in name


def is_antigravity_group(name: str) -> bool:
    return "gemini" in name or "antigravity" in name


def _dict_or_empty(value: Any) -> dict[str, Any]:
    return value if isinstance(value, dict) else {}


def provider_groups(cache: dict[str, Any], provider: str) -> list[dict[str, Any]]:
    providers = _dict_or_empty(cache.get("providers"))
    data = _dict_or_empty(providers.get(provider)) or _dict_or_empty(cache.get(f"{provider}Data"))
    raw_groups = data.get("quotaGroups")
    groups = [g for g in raw_groups if isinstance(g, dict)] if isinstance(raw_groups, list) else []
    if groups:
        return groups
    top_groups = cache.get("quotaGroups")
    if not isinstance(top_groups, list):
        return []
    for group in top_groups:
        if not isinstance(group, dict):
            continue
        name = str(group.get("name") or "").lower()
        if provider == "claude" and is_claude_group(name):
            groups.append(group)
        elif provider == "antigravity" and (is_antigravity_group(name) or "argon" in name):
            groups.append(group)
        elif provider == "codex" and ("codex" in name or "openai" in name):
            groups.append(group)
    return groups


def bucket_view(bucket: Any, group_color: str, now: dt.datetime | None) -> dict[str, Any]:
    b = _dict_or_empty(bucket)
    remaining = remaining_percent(b)
    used = b.get("usedPercent")
    used = clamp_pct(100 - remaining if used is None else used)
    reset = b.get("resetTime") or b.get("resetsAt") or b.get("reset_time") or ""
    return {
        "label": str(b.get("label") or b.get("name") or "Limit"),
        "name": str(b.get("name") or b.get("label") or "Limit"),
        "remainingPercent": remaining,
        "usedPercent": used,
        "burnRateText": str(b.get("burnRateText") or ""),
        "paceMarker": b.get("paceMarker"),
        "paceAhead": bool(b.get("paceAhead", False)),
        "paceText": str(b.get("paceText") or b.get("forecastText") or ""),
        "forecastText": str(b.get("forecastText") or ""),
        "paceSeverity": str(b.get("paceSeverity") or "ok"),
        "resetText": format_reset_time(reset, now),
        "color": str(b.get("color") or group_color),
    }


def provider_overview(cache: dict[str, Any], provider: str, default_model: str,
                      counts: dict[str, Any], now: dt.datetime | None) -> dict[str, Any]:
    cache = _dict_or_empty(cache)
    counts = _dict_or_empty(counts)
    providers = _dict_or_empty(cache.get("providers"))
    data = _dict_or_empty(providers.get(provider)) or _dict_or_empty(cache.get(f"{provider}Data"))
    quota_status = _dict_or_empty(cache.get("quotaStatus"))
    status = _dict_or_empty(quota_status.get(provider))
    raw_model = data.get("currentModel")
    model = str(raw_model) if isinstance(raw_model, str) and raw_model else default_model
    if model.startswith("<"):
        model = default_model
    raw_state = status.get("state")
    state = str(raw_state) if isinstance(raw_state, str) and raw_state else "ok"
    raw_msg = status.get("message")
    message = str(raw_msg) if raw_msg is not None else ""
    return {
        "model": model,
        "activeCount": num(counts.get(provider)),
        "state": state,
        "message": message,
        "quotaGroups": [
            {
                "name": str(group.get("name") or ""),
                "color": str(group.get("color") or ""),
                "buckets": [
                    bucket_view(b, str(group.get("color") or ""), now)
                    for b in (group.get("buckets") if isinstance(group.get("buckets"), list) else [])
                    if isinstance(b, dict)
                ],
            }
            for group in provider_groups(cache, provider)
        ],
    }


def top_tools(tool_usage: Any) -> list[dict[str, Any]]:
    if isinstance(tool_usage, dict):
        items = [(str(name), num(count)) for name, count in tool_usage.items()]
        ranked = sorted(items, key=lambda item: item[1], reverse=True)[:6]
        return [{"name": name, "count": count} for name, count in ranked]
    if isinstance(tool_usage, list):
        out: list[dict[str, Any]] = []
        for item in tool_usage:
            if not isinstance(item, dict):
                continue
            out.append({"name": item.get("name"), "count": num(item.get("count"))})
            if len(out) >= 6:
                break
        return out
    return []


def build_status(cache: dict[str, Any], running: set[str], now: dt.datetime | None = None) -> dict[str, Any]:
    cache = _dict_or_empty(cache)
    running = set(running)
    counts = cache.get("activeAgentCounts")
    if not isinstance(counts, dict):
        counts = {"claude": 0, "antigravity": 0, "codex": 0}
    states = _dict_or_empty(cache.get("agentStates"))
    for key, name in (("claude", "Claude"), ("antigravity", "Antigravity"), ("codex", "Codex")):
        entry = _dict_or_empty(states.get(key))
        if entry.get("active"):
            running.add(name)
    # The count and the summary agree: never fewer than the names shown.
    count = max(sum(num(v) for v in counts.values()), len(running))
    active_names = [name for name in AGENT_ORDER if name in running]

    raw_groups = cache.get("quotaGroups")
    groups = raw_groups if isinstance(raw_groups, list) else []
    by_agent = cache.get("todayTokensByAgent")
    if not isinstance(by_agent, dict):
        by_agent = {"claude": 0, "antigravity": 0, "codex": 0}
    raw_sessions = cache.get("activeSessions")
    active_sessions = raw_sessions if isinstance(raw_sessions, list) else []

    overviews = {p: provider_overview(cache, p, model, counts, now) for p, model in PROVIDERS}
    return {
        "activeAgentCount": count,
        "activeSummary": " + ".join(active_names) + " Active" if active_names else "Idle",
        "claudeQuotaLeft": session_quota(groups, is_claude_group, "5h"),
        "antigravityQuotaLeft": session_quota(groups, is_antigravity_group, "5h"),
        "todayPrompts": num(cache.get("todayPrompts")),
        "todaySteps": num(cache.get("todaySteps")),
        "todayTotalTokens": num(cache.get("todayTotalTokens")),
        "totalPrompts": num(cache.get("totalPrompts")),
        "todayCacheHitRate": num(cache.get("todayCacheHitRate"), float),
        "todayCacheReadTokens": num(cache.get("todayCacheReadTokens")),
        "todayTokensByAgent": by_agent,
        "activeAgentCounts": counts,
        "activeSessions": active_sessions,
        "claudeOverview": overviews["claude"],
        "antigravityOverview": overviews["antigravity"],
        "codexOverview": overviews["codex"],
        "topTools": top_tools(cache.get("toolUsage")),
    }


def read_cache(path: Path = HUB_CACHE) -> dict[str, Any]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def main() -> int:
    print(json.dumps(build_status(read_cache(), running_agents(skip_pid=os.getpid()))))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
