#!/usr/bin/env python3
"""Bluetooth product IDs for the Studio tab (Device page, accessory art).

Usage: accessory_models.py ADDRESS [ADDRESS ...]

Prints one JSON object: {address: {"vendor": "045E", "product": "0921"}}.
The IDs come from the BlueZ Modalias ("usb:v045Ep0921d0030"), which BlueZ
keeps for paired devices, so this also works while an accessory sleeps.
"""

from __future__ import annotations

import concurrent.futures
import json
import re
import subprocess
import sys

MODALIAS = re.compile(r"^\s*Modalias:\s*\w+:v([0-9A-Fa-f]{4})p([0-9A-Fa-f]{4})", re.MULTILINE)
ADDRESS = re.compile(r"^[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}\Z")


def parse_modalias(info: str) -> dict[str, str] | None:
    match = MODALIAS.search(info)
    if not match:
        return None
    return {"vendor": match.group(1).upper(), "product": match.group(2).upper()}


def device_ids(address: str) -> dict[str, str] | None:
    if not ADDRESS.match(address):
        return None
    try:
        out = subprocess.run(["bluetoothctl", "info", address], capture_output=True,
                             text=True, timeout=5, check=False).stdout
    except (OSError, subprocess.TimeoutExpired):
        return None
    return parse_modalias(out)


def main(argv: list[str]) -> int:
    unique = list(dict.fromkeys(argv))
    result: dict[str, dict[str, str]] = {}
    if unique:
        with concurrent.futures.ThreadPoolExecutor(max_workers=min(8, len(unique))) as pool:
            futures = [(address, pool.submit(device_ids, address)) for address in unique]
            for address, future in futures:
                ids = future.result()
                if ids:
                    result[address] = ids
    print(json.dumps(result))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
