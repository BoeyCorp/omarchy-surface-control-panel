#!/usr/bin/env python3
"""Device information for the Studio tab (Device page).

Prints one JSON object: the model and firmware (DMI), the laptop battery
(capacity, design capacity, health, cycles), and the TLP power profile.
Everything here is readable without root.
"""

from __future__ import annotations

import datetime as dt
import json
import subprocess
from pathlib import Path
from typing import Any

DMI = Path("/sys/class/dmi/id")
POWER_SUPPLY = Path("/sys/class/power_supply")
PLATFORM_PROFILE = Path("/sys/firmware/acpi/platform_profile")
_MONTHS = ("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")


def read(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8", errors="replace").strip()
    except OSError:
        return ""


def read_int(path: Path) -> int:
    try:
        return int(read(path))
    except ValueError:
        return -1


def au_date(dmi_date: str) -> str:
    """DMI gives the firmware date in US order (MM/DD/YYYY). Show it in
    Australian order, as the rest of the panel does: "30 Jun 2026". Any other
    form is returned as it is."""
    try:
        d = dt.datetime.strptime(dmi_date, "%m/%d/%Y")
    except ValueError:
        return dmi_date
    return f"{d.day} {_MONTHS[d.month - 1]} {d.year}"


def dmi_info(root: Path = DMI) -> dict[str, str]:
    return {
        "vendor": read(root / "sys_vendor"),
        "product": read(root / "product_name"),
        "firmware": read(root / "bios_version"),
        "firmwareDate": au_date(read(root / "bios_date")),
    }


def laptop_battery(root: Path = POWER_SUPPLY) -> dict[str, Any] | None:
    """The first power supply of type Battery with scope System (or no scope)."""
    for supply in sorted(root.glob("*")):
        if read(supply / "type") != "Battery" or read(supply / "scope") not in ("", "System"):
            continue
        # Capacity in µWh (energy_*) or µAh (charge_*): the ratio is the same.
        full = read_int(supply / "energy_full")
        design = read_int(supply / "energy_full_design")
        if full <= 0 or design <= 0:
            full = read_int(supply / "charge_full")
            design = read_int(supply / "charge_full_design")
        health = round(full * 100 / design) if full > 0 and design > 0 else -1
        return {
            "name": supply.name,
            "manufacturer": read(supply / "manufacturer"),
            "model": read(supply / "model_name"),
            "technology": read(supply / "technology"),
            "cycles": read_int(supply / "cycle_count"),
            "full": full,
            "design": design,
            "healthPercent": health,
        }
    return None


def parse_tlp_profile(tlp_stat: str) -> str:
    """'TLP profile    = performance/AC' -> 'performance'."""
    for line in tlp_stat.splitlines():
        key, _, value = line.partition("=")
        if key.strip() == "TLP profile":
            return value.strip().split("/")[0].strip()
    return ""


def power_profile() -> dict[str, Any]:
    try:
        out = subprocess.run(["tlp-stat", "-s"], capture_output=True, text=True, timeout=3, check=False).stdout
        tlp = parse_tlp_profile(out)
    except (OSError, subprocess.SubprocessError):
        tlp = ""
    return {"tlp": bool(tlp), "profile": tlp or read(PLATFORM_PROFILE)}


def collect() -> dict[str, Any]:
    return {"device": dmi_info(), "battery": laptop_battery(), "power": power_profile()}


if __name__ == "__main__":
    print(json.dumps(collect()))
