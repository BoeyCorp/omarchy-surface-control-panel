#!/usr/bin/env python3
"""Unit tests for Omarchy Surface Control Panel plugin structure and verification."""

from __future__ import annotations

import json
import os
import re
import unittest

PROJECT_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))


class TestPluginStructure(unittest.TestCase):
    def test_manifest_structure(self) -> None:
        """Validate manifest.json ID, default windowing settings, and valid entry points."""
        manifest_path = os.path.join(PROJECT_ROOT, "manifest.json")
        self.assertTrue(os.path.isfile(manifest_path), f"manifest.json missing at {manifest_path}")

        with open(manifest_path, "r", encoding="utf-8") as f:
            manifest = json.load(f)

        # 1. id == "boeycorp.surface-panel"
        self.assertEqual(manifest.get("id"), "boeycorp.surface-panel")

        # 2. Descriptions describe a regular touch app (no full-screen or overlay mode)
        desc = manifest.get("description", "").lower()
        bar_desc = manifest.get("barWidget", {}).get("description", "").lower()
        self.assertNotIn("full-screen", desc)
        self.assertNotIn("fullscreen", desc)
        self.assertNotIn("overlay", bar_desc)

        # 3. defaultMode and showNextEventInBar removed from defaults and schema
        bar_defaults = manifest.get("barWidget", {}).get("defaults", {})
        self.assertNotIn("defaultMode", bar_defaults)
        self.assertNotIn("showNextEventInBar", bar_defaults)

        schema_keys = [item.get("key") for item in manifest.get("barWidget", {}).get("schema", [])]
        self.assertNotIn("defaultMode", schema_keys)
        self.assertNotIn("showNextEventInBar", schema_keys)

        # 4. targetWorkspace == 10
        target_ws = manifest.get("targetWorkspace")
        if target_ws is None:
            target_ws = manifest.get("barWidget", {}).get("defaults", {}).get("targetWorkspace")
        self.assertEqual(target_ws, 10)

        # 5. Valid relative entry points that exist on disk
        entry_points = manifest.get("entryPoints")
        self.assertIsInstance(entry_points, dict, "entryPoints must be a dictionary")
        self.assertGreater(len(entry_points), 0, "entryPoints must not be empty")

        for name, rel_path in entry_points.items():
            self.assertFalse(
                os.path.isabs(rel_path),
                f"Entry point '{name}' path '{rel_path}' must be relative",
            )
            abs_path = os.path.normpath(os.path.join(PROJECT_ROOT, rel_path))
            self.assertTrue(
                os.path.isfile(abs_path),
                f"Entry point '{name}' file does not exist at {abs_path}",
            )

    def test_default_deck_configuration(self) -> None:
        """Validate config/default-deck.json parses cleanly and all tiles have required keys."""
        deck_path = os.path.join(PROJECT_ROOT, "config", "default-deck.json")
        self.assertTrue(os.path.isfile(deck_path), f"default-deck.json missing at {deck_path}")

        with open(deck_path, "r", encoding="utf-8") as f:
            deck = json.load(f)

        self.assertIn("tiles", deck, "default-deck.json must contain 'tiles'")
        tiles = deck["tiles"]
        self.assertIsInstance(tiles, list, "'tiles' must be a list")
        self.assertGreater(len(tiles), 0, "'tiles' list must not be empty")

        required_keys = {"id", "category", "badge", "state", "label", "accent"}
        for idx, tile in enumerate(tiles):
            self.assertIsInstance(tile, dict, f"Tile index {idx} must be an object")
            for req in required_keys:
                self.assertIn(
                    req,
                    tile,
                    f"Tile {idx} ({tile.get('id', 'unnamed')}) missing required key '{req}'",
                )
            # Must define an actionable target (either command or action)
            has_action = ("command" in tile) or ("action" in tile)
            self.assertTrue(
                has_action,
                f"Tile {idx} ({tile.get('id')}) must define 'command' or 'action'",
            )

    def test_hyprland_rule_configuration(self) -> None:
        """Validate config/surface-panel.lua contains regular app window rules (no forced fullscreen)."""
        lua_path = os.path.join(PROJECT_ROOT, "config", "surface-panel.lua")
        self.assertTrue(os.path.isfile(lua_path), f"surface-panel.lua missing at {lua_path}")

        with open(lua_path, "r", encoding="utf-8") as f:
            content = f.read()

        self.assertIn(
            'workspace = "10 silent"',
            content,
            "surface-panel.lua must contain 'workspace = \"10 silent\"'",
        )
        self.assertIn(
            'monitor = "eDP-1"',
            content,
            "surface-panel.lua must contain 'monitor = \"eDP-1\"'",
        )
        self.assertNotIn(
            "fullscreen = true",
            content,
            "surface-panel.lua must not contain 'fullscreen = true'",
        )
        self.assertNotIn(
            "decorate = false",
            content,
            "surface-panel.lua must not contain 'decorate = false'",
        )
        self.assertNotIn(
            "rounding = 0",
            content,
            "surface-panel.lua must not contain 'rounding = 0'",
        )

    def test_qml_balanced_braces(self) -> None:
        """Validate all .qml files under ui/ and services/ have balanced braces {}."""
        qml_files = self._collect_qml_files()
        self.assertGreater(len(qml_files), 0, "No .qml files discovered under ui/ or services/")

        for qml_path in qml_files:
            rel_path = os.path.relpath(qml_path, PROJECT_ROOT)
            with open(qml_path, "r", encoding="utf-8") as f:
                content = f.read()

            depth = 0
            i = 0
            n = len(content)
            line = 1
            while i < n:
                c = content[i]
                if c == "\n":
                    line += 1
                    i += 1
                elif c == "/" and i + 1 < n and content[i + 1] == "/":
                    # Skip single-line comment
                    i += 2
                    while i < n and content[i] != "\n":
                        i += 1
                elif c == "/" and i + 1 < n and content[i + 1] == "*":
                    # Skip multi-line comment
                    i += 2
                    while i + 1 < n and not (content[i] == "*" and content[i + 1] == "/"):
                        if content[i] == "\n":
                            line += 1
                        i += 1
                    i += 2
                elif c in ('"', "'", "`"):
                    quote = c
                    i += 1
                    while i < n and content[i] != quote:
                        if content[i] == "\\":
                            i += 2
                        else:
                            if content[i] == "\n":
                                line += 1
                            i += 1
                    i += 1
                elif c == "{":
                    depth += 1
                    i += 1
                elif c == "}":
                    depth -= 1
                    self.assertGreaterEqual(
                        depth,
                        0,
                        f"Premature closing brace in {rel_path} at line {line}",
                    )
                    i += 1
                else:
                    i += 1

            self.assertEqual(
                depth,
                0,
                f"Unclosed braces in {rel_path} (unclosed count: {depth})",
            )

    def test_event_text_is_plain(self) -> None:
        """Event titles, locations and organizers come from invites: a Text
        that shows them must set Text.PlainText, or markup in an invite
        renders (and can load a remote image)."""
        event_text = re.compile(r"^\s*text:.*(\.title|root\.location|root\.organizer)\b")
        for rel in ("ui/components/AgendaItemCard.qml", "ui/components/EventDetailPopup.qml",
                    "ui/views/CalendarFullView.qml"):
            with open(os.path.join(PROJECT_ROOT, rel), "r", encoding="utf-8") as f:
                lines = f.readlines()
            for i, line in enumerate(lines):
                if event_text.search(line):
                    window = "".join(lines[i:i + 4])
                    self.assertIn("textFormat:", window, f"{rel}:{i + 1} shows event data without textFormat")

    def test_qml_valid_imports(self) -> None:
        """Validate all .qml files under ui/ and services/ have valid import targets."""
        qml_files = self._collect_qml_files()
        self.assertGreater(len(qml_files), 0, "No .qml files discovered")

        import_re = re.compile(r"^\s*import\s+(.+?)\s*$")
        for qml_path in qml_files:
            rel_path = os.path.relpath(qml_path, PROJECT_ROOT)
            with open(qml_path, "r", encoding="utf-8") as f:
                lines = f.readlines()

            for line_no, raw_line in enumerate(lines, 1):
                m = import_re.match(raw_line)
                if not m:
                    continue

                body = m.group(1).strip()
                # Relative import: "path/to/dir" or "path/to/file.js" as Alias
                rel_match = re.match(r'^"([^"]+)"(?:\s+as\s+[A-Za-z0-9_]+)?$', body)
                if rel_match:
                    rel_target = rel_match.group(1)
                    target_abs = os.path.normpath(
                        os.path.join(os.path.dirname(qml_path), rel_target)
                    )
                    self.assertTrue(
                        os.path.exists(target_abs),
                        f"Import target '{rel_target}' in {rel_path}:{line_no} does not exist at {target_abs}",
                    )
                else:
                    # Named module import: e.g. QtQuick 6.11, Quickshell.Io, qs.Commons
                    mod_match = re.match(
                        r"^[A-Za-z0-9_.]+(?:\s+[0-9]+(?:\.[0-9]+)?)?(?:\s+as\s+[A-Za-z0-9_]+)?$",
                        body,
                    )
                    self.assertIsNotNone(
                        mod_match,
                        f"Invalid module import syntax in {rel_path}:{line_no} -> '{body}'",
                    )

    def _collect_qml_files(self) -> list[str]:
        qml_files = []
        for subdir in ("ui", "services"):
            dir_path = os.path.join(PROJECT_ROOT, subdir)
            if not os.path.isdir(dir_path):
                continue
            for root, _, files in os.walk(dir_path):
                for f in files:
                    if f.endswith(".qml"):
                        qml_files.append(os.path.join(root, f))
        return sorted(qml_files)


if __name__ == "__main__":
    unittest.main()
