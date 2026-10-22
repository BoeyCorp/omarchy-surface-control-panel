#!/usr/bin/env python3
"""Agent Hub overview for the Surface Control Panel.

Reads the cache that the boeycorp.agent-hub plugin keeps current
(~/.cache/agent-hub/hub_scanner_cache.json), adds the AI agents that are
running now (from /proc), and prints one JSON object for AgentHubBridge.qml.
"""

from __future__ import annotations

import datetime as dt
import json
import os
from pathlib import Path
from typing import Any

HUB_CACHE = Path.home() / ".cache" / "agent-hub" / "hub_scanner_cache.json"
PROVIDERS = [("claude", "Claude"), ("antigravity", "Gemini"), ("codex", "Codex")]
AGENT_ORDER = ["Claude", "Antigravity", "Codex"]


def classify_process(argv: list[str]) -> str:
    """Return "Claude", "Antigravity", "Codex" or "" for one command line."""
    if not argv or not argv[0]:
        return ""
    prog = os.path.basename(argv[0])
    cmd = " ".join(argv)
    if prog == "claude" or "claude --resume" in cmd:
        return "Claude"
    if prog in ("antigravity", "agy_acp_server.real.par", "localharness_external") or "antigravity-acp" in cmd:
        return "Antigravity"
    # The codex CLI itself, or node running it ("node .../bin/codex ...").
    # Not any command line that only mentions the word (an editor on codex.txt).
    if prog == "codex" or (prog in ("node", "bun") and any(os.path.basename(a) in ("codex", "codex.js") for a in argv[1:3])):
        return "Codex"
    return ""


def running_agents(proc_root: Path = Path("/proc"), skip_pid: int | None = None) -> set[str]:
    found: set[str] = set()
    for entry in proc_root.glob("[0-9]*"):
        if skip_pid is not None and entry.name == str(skip_pid):
            continue
        try:
            raw = (entry / "cmdline").read_bytes().split(b"\x00")
        except OSError:
            continue
        name = classify_process([part.decode("utf-8", "ignore") for part in raw])
        if name:
            found.add(name)
    return found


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
    exact = local.strftime("%I:%M %p").lstrip("0")
    diff = (target - now).total_seconds()
    if diff <= 0:
        countdown = "Resets now"
    else:
        minutes = int(diff // 60)
        hours = minutes // 60
        days = hours // 24
        if days > 0:
            countdown = f"Resets in {days}d {hours % 24}h"
            exact = f"{local.strftime('%a')} {local.day} {local.strftime('%b')}, {exact}"
        elif hours > 0:
            countdown = f"Resets in {hours}h {minutes % 60}m"
        else:
            countdown = f"Resets in {max(1, minutes)}m"
    return f"{countdown} - {exact}"


def clamp_pct(value: Any) -> int:
    return max(0, min(100, num(value)))


def remaining_percent(bucket: dict[str, Any]) -> int:
    """remainingPercent, else remainingFraction * 100, else 100."""
    remaining = bucket.get("remainingPercent")
    if remaining is None:
        fraction = bucket.get("remainingFraction")
        remaining = round(fraction * 100) if fraction is not None else 100
    return clamp_pct(remaining)


def session_quota(groups: list[dict[str, Any]], match: Any, bucket_hint: str) -> int:
    """Remaining percent of the 5-hour (session) bucket of the matching group."""
    left = 100
    for group in groups:
        if not match(group.get("name", "").lower()):
            continue
        for bucket in group.get("buckets") or []:
            if bucket.get("window") in ("5h", "session") or bucket_hint in str(bucket.get("id", "")):
                left = remaining_percent(bucket)
    return left


def is_claude_group(name: str) -> bool:
    return "claude" in name and "gpt" not in name


def is_antigravity_group(name: str) -> bool:
    return "gemini" in name or "antigravity" in name


def provider_groups(cache: dict[str, Any], provider: str) -> list[dict[str, Any]]:
    data = (cache.get("providers") or {}).get(provider) or cache.get(f"{provider}Data") or {}
    groups = list(data.get("quotaGroups") or [])
    if groups:
        return groups
    for group in cache.get("quotaGroups") or []:
        name = group.get("name", "").lower()
        if provider == "claude" and is_claude_group(name):
            groups.append(group)
        elif provider == "antigravity" and (is_antigravity_group(name) or "argon" in name):
            groups.append(group)
        elif provider == "codex" and ("codex" in name or "openai" in name):
            groups.append(group)
    return groups


def bucket_view(bucket: dict[str, Any], group_color: str, now: dt.datetime | None) -> dict[str, Any]:
    remaining = remaining_percent(bucket)
    used = bucket.get("usedPercent")
    used = clamp_pct(100 - remaining if used is None else used)
    reset = bucket.get("resetTime") or bucket.get("resetsAt") or bucket.get("reset_time") or ""
    return {
        "label": bucket.get("label") or bucket.get("name") or "Limit",
        "name": bucket.get("name") or bucket.get("label") or "Limit",
        "remainingPercent": remaining,
        "usedPercent": used,
        "burnRateText": bucket.get("burnRateText") or "",
        "paceMarker": bucket.get("paceMarker"),
        "paceAhead": bool(bucket.get("paceAhead", False)),
        "paceText": bucket.get("paceText") or bucket.get("forecastText") or "",
        "forecastText": bucket.get("forecastText") or "",
        "paceSeverity": bucket.get("paceSeverity") or "ok",
        "resetText": format_reset_time(reset, now),
        "color": bucket.get("color") or group_color,
    }


def num(value: Any, kind: type = int) -> Any:
    """A number from the cache: null, text, or junk becomes 0."""
    try:
        return kind(value or 0)
    except (TypeError, ValueError):
        return kind(0)


def provider_overview(cache: dict[str, Any], provider: str, default_model: str,
                      counts: dict[str, Any], now: dt.datetime | None) -> dict[str, Any]:
    data = (cache.get("providers") or {}).get(provider) or cache.get(f"{provider}Data") or {}
    status = (cache.get("quotaStatus") or {}).get(provider) or {}
    model = data.get("currentModel") or default_model
    if str(model).startswith("<"):
        model = default_model
    return {
        "model": model,
        "activeCount": num(counts.get(provider)),
        "state": status.get("state", "ok"),
        "message": status.get("message", ""),
        "quotaGroups": [
            {
                "name": group.get("name", ""),
                "color": group.get("color", ""),
                "buckets": [bucket_view(b, group.get("color", ""), now) for b in group.get("buckets") or []],
            }
            for group in provider_groups(cache, provider)
        ],
    }


def top_tools(tool_usage: Any) -> list[dict[str, Any]]:
    if isinstance(tool_usage, dict):
        ranked = sorted(tool_usage.items(), key=lambda item: item[1], reverse=True)[:6]
        return [{"name": name, "count": count} for name, count in ranked]
    if isinstance(tool_usage, list):
        return [{"name": item.get("name"), "count": item.get("count")} for item in tool_usage[:6]]
    return []


def build_status(cache: dict[str, Any], running: set[str], now: dt.datetime | None = None) -> dict[str, Any]:
    running = set(running)
    counts = cache.get("activeAgentCounts") or {}
    if not isinstance(counts, dict):
        counts = {"claude": 0, "antigravity": 0, "codex": 0}
    states = cache.get("agentStates") or {}
    for key, name in (("claude", "Claude"), ("antigravity", "Antigravity"), ("codex", "Codex")):
        if states.get(key, {}).get("active"):
            running.add(name)
    # The count and the summary agree: never fewer than the names shown.
    count = max(sum(num(v) for v in counts.values()), len(running))
    active_names = [name for name in AGENT_ORDER if name in running]

    groups = cache.get("quotaGroups") or []
    by_agent = cache.get("todayTokensByAgent")
    if not isinstance(by_agent, dict):
        by_agent = {"claude": 0, "antigravity": 0, "codex": 0}

    overviews = {p: provider_overview(cache, p, model, counts, now) for p, model in PROVIDERS}
    return {
        "activeAgentCount": count,
        "activeSummary": " + ".join(active_names) + " Active" if active_names else "Idle",
        "claudeQuotaLeft": session_quota(groups, is_claude_group, "5"),
        "antigravityQuotaLeft": session_quota(groups, is_antigravity_group, "5h"),
        "todayPrompts": num(cache.get("todayPrompts")),
        "todaySteps": num(cache.get("todaySteps")),
        "todayTotalTokens": num(cache.get("todayTotalTokens")),
        "totalPrompts": num(cache.get("totalPrompts")),
        "todayCacheHitRate": num(cache.get("todayCacheHitRate"), float),
        "todayCacheReadTokens": num(cache.get("todayCacheReadTokens")),
        "todayTokensByAgent": by_agent,
        "activeAgentCounts": counts,
        "activeSessions": cache.get("activeSessions") or [],
        "claudeOverview": overviews["claude"],
        "antigravityOverview": overviews["antigravity"],
        "codexOverview": overviews["codex"],
        "topTools": top_tools(cache.get("toolUsage") or {}),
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
