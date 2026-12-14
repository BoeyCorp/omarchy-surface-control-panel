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
            prev_sig = ""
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
                elif c == "/" and prev_sig in ("", "(", "[", "{", ",", "=", ":", ";", "!", "&", "|", "?", "+", "-", "*", "%", "^", "~", "<", ">"):
                    # Skip JS regex literal so quotes/braces inside /.../ do not confuse parsing
                    i += 1
                    in_class = False
                    while i < n and content[i] != "\n":
                        if content[i] == "\\":
                            i += 2
                            continue
                        if content[i] == "[":
                            in_class = True
                        elif content[i] == "]":
                            in_class = False
                        elif content[i] == "/" and not in_class:
                            i += 1
                            break
                        i += 1
                    prev_sig = "/"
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
                    prev_sig = quote
                elif c == "{":
                    depth += 1
                    prev_sig = "{"
                    i += 1
                elif c == "}":
                    depth -= 1
                    self.assertGreaterEqual(
                        depth,
                        0,
                        f"Premature closing brace in {rel_path} at line {line}",
                    )
                    prev_sig = "}"
                    i += 1
                else:
                    if not c.isspace():
                        prev_sig = c
                    i += 1

            self.assertEqual(
                depth,
                0,
                f"Unclosed braces in {rel_path} (unclosed count: {depth})",
            )

    def test_all_ui_text_has_explicit_format(self) -> None:
        """Every Text {} block under ui/ must explicitly set textFormat:.
        Text.StyledText is permitted only at the 2 sanitized blocks in
        ui/components/EventDetailPopup.qml; all other Text elements must use
        Text.PlainText so dynamic strings cannot render markup or fetch URLs."""
        ui_dir = os.path.join(PROJECT_ROOT, "ui")
        ui_qml_files = []
        for walk_root, _, files in os.walk(ui_dir):
            for fname in sorted(files):
                if fname.endswith(".qml"):
                    ui_qml_files.append(os.path.join(walk_root, fname))
        self.assertGreater(len(ui_qml_files), 0, "No .qml files discovered under ui/")

        styled_count = 0
        violations: list[str] = []

        for qml_path in sorted(ui_qml_files):
            rel_path = os.path.relpath(qml_path, PROJECT_ROOT)
            with open(qml_path, "r", encoding="utf-8") as f:
                content = f.read()

            # Strip comments while preserving newlines for accurate line numbers.
            stripped = self._strip_qml_comments_preserve_lines(content)

            for m in re.finditer(r"(?<![A-Za-z0-9_.])Text\s*\{", stripped):
                start_line = stripped.count("\n", 0, m.start()) + 1
                body_start = m.end()
                body_end = self._find_matching_brace(stripped, body_start - 1)
                self.assertIsNotNone(body_end, f"Unclosed Text block at {rel_path}:{start_line}")
                top_level_body = self._extract_top_level_block(stripped[body_start:body_end])
                fmt_match = re.search(r"(?<![A-Za-z0-9_])textFormat\s*:\s*([^\n;]+)", top_level_body)
                if not fmt_match:
                    violations.append(f"{rel_path}:{start_line} missing explicit textFormat:")
                    continue
                fmt_expr = fmt_match.group(1).strip()
                if "Text.StyledText" in fmt_expr:
                    if rel_path != "ui/components/EventDetailPopup.qml":
                        violations.append(f"{rel_path}:{start_line} uses Text.StyledText outside EventDetailPopup.qml")
                    else:
                        styled_count += 1
                        self.assertIn(
                            "sanitizeRichHtml",
                            top_level_body,
                            f"{rel_path}:{start_line} uses Text.StyledText without sanitizeRichHtml",
                        )
                elif "Text.PlainText" not in fmt_expr:
                    violations.append(f"{rel_path}:{start_line} must use Text.PlainText (got: {fmt_expr})")

        self.assertEqual(violations, [], "Text elements without valid explicit textFormat:\n" + "\n".join(violations))
        self.assertEqual(styled_count, 2, f"Expected exactly 2 sanitized StyledText blocks in EventDetailPopup.qml, found {styled_count}")

    @staticmethod
    def _strip_qml_comments_preserve_lines(content: str) -> str:
        out: list[str] = []
        i = 0
        n = len(content)
        while i < n:
            c = content[i]
            if c == "/" and i + 1 < n and content[i + 1] == "/":
                while i < n and content[i] != "\n":
                    out.append(" ")
                    i += 1
            elif c == "/" and i + 1 < n and content[i + 1] == "*":
                out.append("  ")
                i += 2
                while i + 1 < n and not (content[i] == "*" and content[i + 1] == "/"):
                    out.append("\n" if content[i] == "\n" else " ")
                    i += 1
                if i + 1 < n:
                    out.append("  ")
                    i += 2
            elif c in ('"', "'", "`"):
                quote = c
                out.append(c)
                i += 1
                while i < n and content[i] != quote:
                    if content[i] == "\\" and i + 1 < n:
                        out.append(content[i:i + 2])
                        i += 2
                    else:
                        out.append(content[i])
                        i += 1
                if i < n:
                    out.append(content[i])
                    i += 1
            else:
                out.append(c)
                i += 1
        return "".join(out)

    @staticmethod
    def _find_matching_brace(text: str, open_idx: int) -> int | None:
        depth = 0
        i = open_idx
        n = len(text)
        while i < n:
            c = text[i]
            if c in ('"', "'", "`"):
                quote = c
                i += 1
                while i < n and text[i] != quote:
                    if text[i] == "\\":
                        i += 2
                    else:
                        i += 1
                i += 1
            elif c == "{":
                depth += 1
                i += 1
            elif c == "}":
                depth -= 1
                if depth == 0:
                    return i
                i += 1
            else:
                i += 1
        return None

    @staticmethod
    def _extract_top_level_block(body: str) -> str:
        """Keep only characters at brace depth 0 (exclude nested child items)."""
        out: list[str] = []
        depth = 0
        i = 0
        n = len(body)
        while i < n:
            c = body[i]
            if c in ('"', "'", "`"):
                quote = c
                if depth == 0:
                    out.append(c)
                i += 1
                while i < n and body[i] != quote:
                    if body[i] == "\\" and i + 1 < n:
                        if depth == 0:
                            out.append(body[i:i + 2])
                        i += 2
                    else:
                        if depth == 0:
                            out.append(body[i])
                        i += 1
                if i < n:
                    if depth == 0:
                        out.append(body[i])
                    i += 1
            elif c == "{":
                depth += 1
                i += 1
            elif c == "}":
                depth = max(0, depth - 1)
                i += 1
            else:
                if depth == 0:
                    out.append(c)
                i += 1
        return "".join(out)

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


class TestOmarchyPluginContract(unittest.TestCase):
    """The checks of `omarchy plugin validate`, so CI fails on what the shell rejects."""

    KIND_ENTRY_POINTS = {
        "bar": "bar",
        "bar-widget": "barWidget",
        "menu": "menu",
        "overlay": "overlay",
        "panel": "panel",
        "service": "service",
    }
    SECTIONS = {"left", "centerBegin", "center", "centerEnd", "tray", "right"}

    def setUp(self) -> None:
        with open(os.path.join(PROJECT_ROOT, "manifest.json"), "r", encoding="utf-8") as f:
            self.manifest = json.load(f)

    def test_schema_version_and_required_fields(self) -> None:
        self.assertIs(type(self.manifest.get("schemaVersion")), int)
        self.assertEqual(self.manifest["schemaVersion"], 1)
        for field in ("id", "name", "version", "kinds", "entryPoints"):
            self.assertIn(field, self.manifest)

    def test_id_is_valid_and_not_reserved(self) -> None:
        plugin_id = self.manifest["id"]
        self.assertRegex(plugin_id, r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
        self.assertNotIn("..", plugin_id)
        self.assertFalse(plugin_id.startswith("omarchy."))

    def test_each_kind_has_its_entry_point(self) -> None:
        kinds = self.manifest["kinds"]
        self.assertIsInstance(kinds, list)
        self.assertGreater(len(kinds), 0)
        for kind in kinds:
            key = self.KIND_ENTRY_POINTS.get(kind)
            if key:
                self.assertIn(key, self.manifest["entryPoints"], f"kind '{kind}' needs entryPoints.{key}")

    def test_entry_points_are_safe(self) -> None:
        for rel_path in self.manifest["entryPoints"].values():
            self.assertTrue(rel_path)
            self.assertNotIn("\n", rel_path)
            self.assertFalse(rel_path.startswith("/"))
            self.assertNotIn("..", rel_path)
            self.assertTrue(os.path.isfile(os.path.join(PROJECT_ROOT, rel_path)))

    def test_default_section(self) -> None:
        section = self.manifest.get("barWidget", {}).get("defaultSection")
        if section is not None:
            self.assertIn(section, self.SECTIONS)

    def test_no_symlinks_in_plugin_folder(self) -> None:
        for root, dirs, files in os.walk(PROJECT_ROOT):
            dirs[:] = [d for d in dirs if d != ".git"]
            for name in dirs + files:
                path = os.path.join(root, name)
                self.assertFalse(os.path.islink(path), f"symlinks are not allowed in a plugin folder: {path}")

    def test_english_catalog_has_every_used_key(self) -> None:
        with open(os.path.join(PROJECT_ROOT, "i18n", "en.json"), "r", encoding="utf-8") as f:
            catalog = json.load(f)
        key_re = r'"([A-Za-z][A-Za-z0-9_-]*(?:\.[A-Za-z0-9_-]+)+)"'
        used: set[str] = set()
        model_text: dict[str, str] = {}
        for folder in ("ui", "services", "model"):
            for root, _, files in os.walk(os.path.join(PROJECT_ROOT, folder)):
                for name in files:
                    if not name.endswith((".qml", ".js")):
                        continue
                    with open(os.path.join(root, name), "r", encoding="utf-8") as f:
                        source = f.read()
                    for call in re.findall(r"strings\.tn?\((.*)\)", source):
                        used.update(re.findall(key_re, call))
                    # The JS models: tr(t, "key", "English", ...).
                    for key, english in re.findall(r'\btr\(t, "([^"]+)", "((?:[^"\\]|\\.)*)"', source):
                        used.add(key)
                        model_text[key] = json.loads('"' + english + '"')
        # Keys built from ids.
        for tab in ("home", "calendar", "deck", "board", "studio"):
            used.update({f"dock.{tab}", f"dock.{tab}.short"})
        self.assertEqual(sorted(used - set(catalog)), [])
        # The English fallback in a model must be the text of the catalog.
        for key, english in model_text.items():
            self.assertEqual(catalog[key], english, key)

    def test_catalog_strings_are_plain_text(self) -> None:
        with open(os.path.join(PROJECT_ROOT, "i18n", "en.json"), "r", encoding="utf-8") as f:
            catalog = json.load(f)
        for key, value in catalog.items():
            forms = value.values() if isinstance(value, dict) else [value]
            for text in forms:
                self.assertIsInstance(text, str, key)
                self.assertNotRegex(text, r"<[A-Za-z/]", f"{key} looks like markup")


if __name__ == "__main__":
    unittest.main()
