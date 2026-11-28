#!/usr/bin/env python3
"""Comprehensive unit tests for the Microsoft 365 ICS / Omaoutlook calendar engine and CalendarModel."""

from __future__ import annotations

import datetime as dt
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

from scripts.m365_calendar import (
    combine_sync_states,
    fetch_ics_text as _fetch_ics_text,
    merge_partial_m365,
    parse_ics_events as _parse_ics_events,
    private_dir,
    write_private,
    add_local_event,
    body_from_source,
    delete_local_event,
    extract_meeting_url,
    load_local_events,
    load_omaoutlook_calendar,
    normalize_m365_rest_item,
    parse_ics_events,
    parse_organizer,
    paste_ics_from_clipboard,
    snappy_decompress,
    unfold_ics_lines,
    unwrap_redirect_url,
    body_from_source as _body,
    fetch_ics_text,
    m365_pages,
)


SAMPLE_M365_ICS = """BEGIN:VCALENDAR
METHOD:PUBLISH
PRODID:Microsoft Exchange Server 2010
VERSION:2.0
BEGIN:VEVENT
UID:040000008200E00074C5B7101A82E008-001
SUMMARY:Architecture Sync & Q4 Planning
DTSTART:20261018T040000Z
DTEND:20261018T044500Z
LOCATION:Microsoft Teams Meeting
DESCRIPTION:Join the call at https://teams.microsoft.com/l/meetup-join/19%3
 ameeting_abc123%40thread.v2/0?context=%7b%22Tid%22%3a%22111%22%7d
X-MICROSOFT-CDO-BUSYSTATUS:BUSY
END:VEVENT
BEGIN:VEVENT
UID:040000008200E00074C5B7101A82E008-002
SUMMARY:Daily Standup
DTSTART:20261018T020000Z
DTEND:20261018T021500Z
RRULE:FREQ=DAILY;UNTIL=20261020T235959Z
X-MICROSOFT-CDO-BUSYSTATUS:TENTATIVE
END:VEVENT
END:VCALENDAR
"""


class TestM365Calendar(unittest.TestCase):
    def test_unfold_ics_lines_joins_continuation(self) -> None:
        lines = unfold_ics_lines(SAMPLE_M365_ICS)
        desc_lines = [line for line in lines if line.startswith("DESCRIPTION:")]
        self.assertEqual(len(desc_lines), 1)
        self.assertIn("19%3ameeting_abc123", desc_lines[0])

    def test_parse_ics_events_extracts_teams_url_and_recurrence(self) -> None:
        tz = dt.timezone(dt.timedelta(hours=8))
        start = dt.datetime(2026, 10, 18, 0, 0, tzinfo=tz)
        end = dt.datetime(2026, 10, 21, 23, 59, tzinfo=tz)
        events = parse_ics_events(SAMPLE_M365_ICS, start, end)

        # 1 single event + 3 daily standup occurrences (Oct 18, 19, 20)
        self.assertEqual(len(events), 4)
        arch_events = [e for e in events if "Architecture Sync" in e["title"]]
        self.assertEqual(len(arch_events), 1)
        self.assertTrue(
            arch_events[0]["teamsUrl"].startswith(
                "https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc123"
            )
        )
        self.assertEqual(arch_events[0]["startText"], "12:00 PM")
        self.assertEqual(arch_events[0]["endText"], "12:45 PM")
        self.assertEqual(arch_events[0]["dateKey"], "2026-10-18")
        self.assertEqual(arch_events[0]["status"], "BUSY")
        self.assertFalse(arch_events[0]["isAllDay"])

    def test_rrule_byday_weekly_recurrence(self) -> None:
        # Oct 19 2026 is Monday
        ics = """BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:byday-test-001
SUMMARY:Weekly Triage
DTSTART:20261019T090000Z
DTEND:20261019T093000Z
RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR;UNTIL=20261025T235959Z
END:VEVENT
END:VCALENDAR
"""
        tz = dt.timezone.utc
        start = dt.datetime(2026, 10, 18, 0, 0, tzinfo=tz)
        end = dt.datetime(2026, 10, 26, 23, 59, tzinfo=tz)
        events = parse_ics_events(ics, start, end)

        # Oct 19 (Mon), Oct 21 (Wed), Oct 23 (Fri)
        self.assertEqual(len(events), 3)
        dates = [e["dateKey"] for e in events]
        self.assertEqual(dates, ["2026-10-19", "2026-10-21", "2026-10-23"])

    def test_tzid_windows_and_utc_zones(self) -> None:
        ics = """BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:tzid-sydney
SUMMARY:Sydney Meeting
DTSTART;TZID=AUS Eastern Standard Time:20260811T130000
DTEND;TZID=AUS Eastern Standard Time:20260811T133000
END:VEVENT
BEGIN:VEVENT
UID:tzid-utc
SUMMARY:UTC Reminder
DTSTART;TZID=UTC:20261018T052129
DTEND;TZID=UTC:20261018T054129
END:VEVENT
END:VCALENDAR
"""
        perth = dt.timezone(dt.timedelta(hours=8))
        start = dt.datetime(2026, 8, 1, 0, 0, tzinfo=perth)
        end = dt.datetime(2026, 10, 31, 23, 59, tzinfo=perth)
        events = {e["title"]: e for e in parse_ics_events(ics, start, end)}

        # 13:00 Sydney (UTC+10 in August) is 11:00 in Perth.
        self.assertEqual(events["Sydney Meeting"]["startText"], "11:00 AM")
        # 05:21 UTC is 13:21 in Perth.
        self.assertEqual(events["UTC Reminder"]["startText"], "1:21 PM")

    def test_tzid_weekly_recurrence_keeps_wall_clock_across_dst(self) -> None:
        # Sydney starts DST on Sun 4 Oct 2026. A 9:00 Sydney meeting moves
        # from 7:00 to 6:00 in Perth, which has no DST.
        ics = """BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:tzid-weekly
SUMMARY:Weekly Sydney
DTSTART;TZID=AUS Eastern Standard Time:20260928T090000
DTEND;TZID=AUS Eastern Standard Time:20260928T093000
RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=2
END:VEVENT
END:VCALENDAR
"""
        perth = dt.timezone(dt.timedelta(hours=8))
        start = dt.datetime(2026, 9, 1, 0, 0, tzinfo=perth)
        end = dt.datetime(2026, 10, 31, 23, 59, tzinfo=perth)
        events = parse_ics_events(ics, start, end)

        self.assertEqual([e["dateKey"] for e in events], ["2026-09-28", "2026-10-05"])
        self.assertEqual([e["startText"] for e in events], ["7:00 AM", "6:00 AM"])

    def test_plain_body_links_use_display_name(self) -> None:
        text = (
            "Join Microsoft Teams Meeting<https://teams.microsoft.com/l/meetup-join/abc?x=1&y=2>\n"
            "Learn more<https://www.google.com/url?q=https%3A%2F%2Faka.ms%2FJoinTeamsMeeting&sa=D>\n"
            "Docs: https://example.com/page."
        )
        plain, rich = body_from_source(text)
        self.assertEqual(plain, "Join Microsoft Teams Meeting\nLearn more\nDocs: example.com/page.")
        self.assertIn(
            '<a href="https://teams.microsoft.com/l/meetup-join/abc?x=1&amp;y=2">Join Microsoft Teams Meeting</a><br>',
            rich,
        )
        # Google redirect is removed.
        self.assertIn('<a href="https://aka.ms/JoinTeamsMeeting">Learn more</a>', rich)
        # Bare URL is linked; the trailing full stop stays outside the link.
        self.assertIn('Docs: <a href="https://example.com/page">example.com/page</a>.', rich)

    def test_html_body_links_and_escaping(self) -> None:
        source = (
            "<html><head><style>p{color:red}</style></head><body>"
            "<p>Agenda &amp; notes: <a href=\"https://contoso.com/a?b=1&amp;c=2\">Project <b>Plan</b></a></p>"
            "<div>Line&nbsp;two<br>1 &lt; 2</div>"
            "<a href=\"javascript:alert(1)\">bad</a>"
            "</body></html>"
        )
        plain, rich = body_from_source(source, is_html=True)
        self.assertEqual(plain, "Agenda & notes: Project Plan\nLine two\n1 < 2\nbad")
        self.assertIn('Agenda &amp; notes: <a href="https://contoso.com/a?b=1&amp;c=2">Project Plan</a>', rich)
        self.assertIn("1 &lt; 2", rich)
        self.assertNotIn("javascript", rich)

    def test_double_escaped_href(self) -> None:
        source = '<a href="https://teams.microsoft.com/meetingOptions/?a=1&amp;amp;b=2">Meeting Options</a>'
        _, rich = body_from_source(source, is_html=True)
        self.assertIn('href="https://teams.microsoft.com/meetingOptions/?a=1&amp;b=2"', rich)
        self.assertNotIn("color:red", rich)

    def test_unwrap_redirect_url(self) -> None:
        self.assertEqual(
            unwrap_redirect_url("https://nam12.safelinks.protection.outlook.com/?url=https%3A%2F%2Fexample.com%2Fx&data=1"),
            "https://example.com/x",
        )
        self.assertEqual(unwrap_redirect_url("https://example.com/y"), "https://example.com/y")

    def test_exdate_exclusions(self) -> None:
        ics = """BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:exdate-test-001
SUMMARY:Weekly Sync
DTSTART:20261019T100000Z
DTEND:20261019T110000Z
RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR;UNTIL=20261025T235959Z
EXDATE:20261021T100000Z
END:VEVENT
END:VCALENDAR
"""
        tz = dt.timezone.utc
        start = dt.datetime(2026, 10, 18, 0, 0, tzinfo=tz)
        end = dt.datetime(2026, 10, 26, 23, 59, tzinfo=tz)
        events = parse_ics_events(ics, start, end)

        # Oct 21 is excluded, leaving Oct 19 and Oct 23
        self.assertEqual(len(events), 2)
        dates = [e["dateKey"] for e in events]
        self.assertEqual(dates, ["2026-10-19", "2026-10-23"])

    def test_exdate_date_only_exclusion(self) -> None:
        ics = """BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:exdate-date-001
SUMMARY:Daily Check-in
DTSTART:20261019T080000Z
DTEND:20261019T083000Z
RRULE:FREQ=DAILY;UNTIL=20261022T235959Z
EXDATE;VALUE=DATE:20261020
END:VEVENT
END:VCALENDAR
"""
        tz = dt.timezone.utc
        start = dt.datetime(2026, 10, 18, 0, 0, tzinfo=tz)
        end = dt.datetime(2026, 10, 23, 23, 59, tzinfo=tz)
        events = parse_ics_events(ics, start, end)

        # Oct 19, 21, 22 (Oct 20 is excluded)
        self.assertEqual(len(events), 3)
        dates = [e["dateKey"] for e in events]
        self.assertEqual(dates, ["2026-10-19", "2026-10-21", "2026-10-22"])

    def test_all_day_event(self) -> None:
        ics = """BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:allday-001
SUMMARY:Microsoft Build Conference
DTSTART;VALUE=DATE:20261020
DTEND;VALUE=DATE:20261021
X-MICROSOFT-CDO-BUSYSTATUS:OOF
END:VEVENT
END:VCALENDAR
"""
        tz = dt.timezone(dt.timedelta(hours=8))
        start = dt.datetime(2026, 10, 18, 0, 0, tzinfo=tz)
        end = dt.datetime(2026, 10, 25, 23, 59, tzinfo=tz)
        events = parse_ics_events(ics, start, end)

        self.assertEqual(len(events), 1)
        ev = events[0]
        self.assertTrue(ev["isAllDay"])
        self.assertEqual(ev["title"], "Microsoft Build Conference")
        self.assertEqual(ev["dateKey"], "2026-10-20")
        self.assertEqual(ev["startText"], "All Day")
        self.assertEqual(ev["endText"], "All Day")
        self.assertEqual(ev["status"], "OOF")

    def test_organizer_parsing(self) -> None:
        # CN with quotes
        cn1 = parse_organizer('ORGANIZER;CN="Satya Nadella"', "mailto:satya@microsoft.com")
        self.assertEqual(cn1, "Satya Nadella")

        # CN without quotes
        cn2 = parse_organizer("ORGANIZER;CN=Amy Hood;ROLE=REQ", "mailto:amy@microsoft.com")
        self.assertEqual(cn2, "Amy Hood")

        # Email only in val_part
        cn3 = parse_organizer("ORGANIZER", "mailto:admin@example.com")
        self.assertEqual(cn3, "admin@example.com")

        # In complete ICS
        ics = """BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:org-test-001
SUMMARY:Executive Sync
ORGANIZER;CN="Brad Smith":mailto:brad@microsoft.com
DTSTART:20261020T140000Z
DTEND:20261020T150000Z
END:VEVENT
END:VCALENDAR
"""
        tz = dt.timezone.utc
        start = dt.datetime(2026, 10, 18, 0, 0, tzinfo=tz)
        end = dt.datetime(2026, 10, 25, 23, 59, tzinfo=tz)
        events = parse_ics_events(ics, start, end)
        self.assertEqual(len(events), 1)
        self.assertEqual(events[0]["organizer"], "Brad Smith")

    def test_busystatus_parsing(self) -> None:
        statuses = ["FREE", "TENTATIVE", "BUSY", "OOF"]
        for st in statuses:
            ics = f"""BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:busy-{st}
SUMMARY:Status Test {st}
DTSTART:20261020T140000Z
DTEND:20261020T150000Z
X-MICROSOFT-CDO-BUSYSTATUS:{st}
END:VEVENT
END:VCALENDAR
"""
            tz = dt.timezone.utc
            start = dt.datetime(2026, 10, 18, 0, 0, tzinfo=tz)
            end = dt.datetime(2026, 10, 25, 23, 59, tzinfo=tz)
            events = parse_ics_events(ics, start, end)
            self.assertEqual(len(events), 1)
            self.assertEqual(events[0]["status"], st)

    def test_meeting_url_extraction(self) -> None:
        teams_join = "https://teams.microsoft.com/l/meetup-join/19%3ameeting_xyz%40thread.v2/0"
        teams_live = "https://teams.live.com/meet/9876543210"
        zoom_url = "https://us02web.zoom.us/j/1234567890?pwd=secretpassword"
        gmeet_url = "https://meet.google.com/abc-defg-hij"

        self.assertEqual(extract_meeting_url(f"Join via {teams_join}"), teams_join)
        self.assertEqual(extract_meeting_url(f"Call: {teams_live}"), teams_live)
        self.assertEqual(extract_meeting_url(f"Zoom meeting at {zoom_url} please be on time"), zoom_url)
        self.assertEqual(extract_meeting_url(f"Google meet: {gmeet_url}"), gmeet_url)

    def test_local_event_add_and_delete(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            with patch.dict(os.environ, {"XDG_STATE_HOME": tmpdir}):
                # Mock create_m365_remote_event to None so purely local storage logic is exercised
                with patch("scripts.m365_calendar.create_m365_remote_event", return_value=None):
                    tz = dt.timezone(dt.timedelta(hours=8))
                    now = dt.datetime.now(tz=tz)
                    w_start = now - dt.timedelta(days=1)
                    w_end = now + dt.timedelta(days=2)

                    # Initially empty
                    events = load_local_events(tz, w_start, w_end)
                    self.assertEqual(len(events), 0)

                    # Add a local event
                    added = add_local_event(
                        title="Standup Reminder",
                        offset_minutes=10,
                        duration_minutes=20,
                        teams_url="https://teams.microsoft.com/l/meetup-join/123",
                    )
                    self.assertTrue(added["id"].startswith("local-"))

                    # Verify loaded
                    events = load_local_events(tz, w_start, w_end)
                    self.assertEqual(len(events), 1)
                    self.assertEqual(events[0]["title"], "Standup Reminder")
                    self.assertEqual(events[0]["status"], "REMINDER")
                    self.assertEqual(events[0]["teamsUrl"], "https://teams.microsoft.com/l/meetup-join/123")

                    # Delete the event
                    deleted = delete_local_event(added["id"])
                    self.assertTrue(deleted)

                    # Verify gone
                    events = load_local_events(tz, w_start, w_end)
                    self.assertEqual(len(events), 0)

    def test_omaoutlook_calendar_reading(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            with patch.dict(os.environ, {"XDG_RUNTIME_DIR": tmpdir}):
                oma_dir = Path(tmpdir) / "omaoutlook"
                oma_dir.mkdir(parents=True, exist_ok=True)
                cal_file = oma_dir / "calendar.json"

                tz = dt.timezone.utc
                now = dt.datetime(2026, 10, 18, 10, 0, tzinfo=tz)
                start_ms = int(now.timestamp() * 1000)
                end_ms = start_ms + 3600000

                sample_data = {
                    "events": [
                        {
                            "id": "oma-001",
                            "subject": "Omaoutlook Board Review",
                            "startMs": start_ms,
                            "endMs": end_ms,
                            "location": "Boardroom Alpha",
                            "teamsUrl": "https://teams.microsoft.com/l/meetup-join/oma",
                            "status": "BUSY",
                            "organizer": {"emailAddress": {"name": "Chief Architect", "address": "chief@boey.org"}},
                        }
                    ]
                }
                cal_file.write_text(json.dumps(sample_data), encoding="utf-8")

                w_start = now - dt.timedelta(days=1)
                w_end = now + dt.timedelta(days=2)
                events = load_omaoutlook_calendar(tz, w_start, w_end)

                self.assertEqual(len(events), 1)
                self.assertEqual(events[0]["id"], "oma-001")
                self.assertEqual(events[0]["title"], "Omaoutlook Board Review")
                self.assertEqual(events[0]["organizer"], "Chief Architect")
                self.assertEqual(events[0]["source"], "omaoutlook")

    def test_paste_ics_from_clipboard(self) -> None:
        with tempfile.TemporaryDirectory() as tmpcfg:
            with patch.dict(os.environ, {"XDG_CONFIG_HOME": tmpcfg}):
                # Mock successful wl-paste with webcal URL
                with patch("subprocess.run") as mock_run:
                    mock_run.return_value = MagicMock(returncode=0, stdout="webcal://outlook.office365.com/owa/calendar/test.ics\n")
                    res = paste_ics_from_clipboard()
                    self.assertTrue(res)

                    cfg_file = Path(tmpcfg) / "omarchy" / "surface-panel" / "m365.json"
                    self.assertTrue(cfg_file.is_file())
                    cfg = json.loads(cfg_file.read_text(encoding="utf-8"))
                    self.assertEqual(cfg.get("icsUrl"), "webcal://outlook.office365.com/owa/calendar/test.ics")

                # Mock invalid clipboard content
                with patch("subprocess.run") as mock_run:
                    mock_run.return_value = MagicMock(returncode=0, stdout="not-a-url\n")
                    res = paste_ics_from_clipboard()
                    self.assertFalse(res)

    def test_snappy_decompress_literal(self) -> None:
        """Test snappy_decompress with literal blocks of various sizes."""
        # Short literal: length 5 -> ulen 5, tag (4 << 2) | 0 = 0x10
        raw = b"\x05\x10hello"
        self.assertEqual(snappy_decompress(raw), b"hello")

        # Literal length 11: 'hello world' -> tag ((11 - 1) << 2) = 40 (0x28)
        raw_hw = b"\x0b\x28hello world"
        self.assertEqual(snappy_decompress(raw_hw), b"hello world")

        # Literal with extra length bytes (length > 60, e.g. 64)
        # ulen = 64, tag = (60 << 2) | 0 = 240 (0xF0), extra byte = 63 (0x3F)
        payload = b"X" * 64
        raw_long = bytes([64, 0xF0, 63]) + payload
        self.assertEqual(snappy_decompress(raw_long), payload)

    def test_snappy_decompress_copies(self) -> None:
        """Test snappy_decompress with 1-byte and 2-byte offset copy operations."""
        # 1-byte offset copy (ttype 1):
        # Uncompressed len = 16. Literal 8 bytes '12345678' (tag = 7 << 2 = 28)
        # Copy 8 bytes: length = 8 -> ((8-4) << 2) | 1 = 17 (0x11), offset = 8
        raw_copy1 = bytes([16, 28]) + b"12345678" + bytes([17, 8])
        self.assertEqual(snappy_decompress(raw_copy1), b"1234567812345678")

        # 2-byte offset copy (ttype 2):
        # Uncompressed len = 16. Literal 8 bytes 'ABCDEFGH' (tag = 28)
        # Copy 8 bytes: tag = ((8-1) << 2) | 2 = 30 (0x1E), offset = 8 (little endian 8, 0)
        raw_copy2 = bytes([16, 28]) + b"ABCDEFGH" + bytes([30, 8, 0])
        self.assertEqual(snappy_decompress(raw_copy2), b"ABCDEFGHABCDEFGH")

    def test_snappy_decompress_edge_cases(self) -> None:
        """Test snappy_decompress on empty or truncated data."""
        self.assertEqual(snappy_decompress(b""), b"")
        # Incomplete buffer
        self.assertEqual(snappy_decompress(b"\x20\x10"), b"")

    def test_normalize_m365_rest_item_standard(self) -> None:
        """Test normalization of standard Outlook REST v2.0 / Graph event payload."""
        tz = dt.timezone(dt.timedelta(hours=8))
        item = {
            "Id": "rest-evt-001",
            "Subject": "Quarterly Planning & Architecture",
            "Start": {"DateTime": "2026-10-18T02:00:00Z", "TimeZone": "UTC"},
            "End": {"DateTime": "2026-10-18T03:30:00Z", "TimeZone": "UTC"},
            "IsAllDay": False,
            "ShowAs": "Busy",
            "Location": {"DisplayName": "Redmond Conference 42"},
            "OnlineMeetingUrl": "https://teams.microsoft.com/l/meetup-join/q4plan",
            "Organizer": {"EmailAddress": {"Name": "Satya Nadella", "Address": "satya@microsoft.com"}},
        }
        res = normalize_m365_rest_item(item, tz)
        self.assertIsNotNone(res)
        assert res is not None
        self.assertEqual(res["id"], "rest-evt-001")
        self.assertEqual(res["title"], "Quarterly Planning & Architecture")
        self.assertEqual(res["startText"], "10:00 AM")
        self.assertEqual(res["endText"], "11:30 AM")
        self.assertEqual(res["dateKey"], "2026-10-18")
        self.assertEqual(res["location"], "Redmond Conference 42")
        self.assertEqual(res["teamsUrl"], "https://teams.microsoft.com/l/meetup-join/q4plan")
        self.assertEqual(res["status"], "BUSY")
        self.assertEqual(res["source"], "m365")
        self.assertFalse(res["isAllDay"])
        self.assertEqual(res["organizer"], "Satya Nadella")

    def test_normalize_m365_rest_item_attendees_and_html_body(self) -> None:
        tz = dt.timezone(dt.timedelta(hours=8))
        item = {
            "Id": "rest-evt-002",
            "Subject": "Partner Sync",
            "Start": {"DateTime": "2026-10-18T02:00:00Z", "TimeZone": "UTC"},
            "End": {"DateTime": "2026-10-18T02:30:00Z", "TimeZone": "UTC"},
            "ShowAs": "Tentative",
            "BodyPreview": "Join the meeting",
            "Body": {
                "ContentType": "HTML",
                "Content": '<p><a href="https://teams.microsoft.com/l/meetup-join/xyz?a=1&amp;b=2">Join Microsoft Teams Meeting</a></p>',
            },
            "Attendees": [
                {"EmailAddress": {"Name": "Ann", "Address": "ann@example.com"}, "Type": "Required",
                 "Status": {"Response": "Accepted"}},
            ],
        }
        res = normalize_m365_rest_item(item, tz)
        assert res is not None
        # The attendee status must not replace the event status.
        self.assertEqual(res["status"], "TENTATIVE")
        self.assertEqual(res["attendees"][0]["response"], "Accepted")
        # The Teams link in the body becomes the join URL.
        self.assertEqual(res["teamsUrl"], "https://teams.microsoft.com/l/meetup-join/xyz?a=1&b=2")
        self.assertEqual(res["body"], "Join Microsoft Teams Meeting")
        self.assertIn(">Join Microsoft Teams Meeting</a>", res["bodyHtml"])

    def test_normalize_m365_rest_item_all_day_and_statuses(self) -> None:
        """Test normalize_m365_rest_item with all-day events and various status codes."""
        tz = dt.timezone.utc
        item = {
            "id": "ad-001",
            "subject": "Company Hackathon",
            "start": {"dateTime": "2026-10-25T00:00:00"},
            "end": {"dateTime": "2026-10-26T00:00:00"},
            "isAllDay": True,
            "showAs": "OOF",
            "organizer": {"emailAddress": {"name": "Hackathon Leads"}},
        }
        res = normalize_m365_rest_item(item, tz)
        self.assertIsNotNone(res)
        assert res is not None
        self.assertEqual(res["id"], "ad-001")
        self.assertTrue(res["isAllDay"])
        self.assertEqual(res["startText"], "All Day")
        self.assertEqual(res["endText"], "All Day")
        self.assertEqual(res["status"], "OOF")
        self.assertEqual(res["organizer"], "Hackathon Leads")

        # Test Free status
        item["showAs"] = "Free"
        res_free = normalize_m365_rest_item(item, tz)
        self.assertIsNotNone(res_free)
        assert res_free is not None
        self.assertEqual(res_free["status"], "FREE")

        # Test Tentative status
        item["showAs"] = "Tentative"
        res_tentative = normalize_m365_rest_item(item, tz)
        self.assertIsNotNone(res_tentative)
        assert res_tentative is not None
        self.assertEqual(res_tentative["status"], "TENTATIVE")

    def test_normalize_m365_rest_item_window_filtering_and_invalid(self) -> None:
        """Test normalize_m365_rest_item date window filtering and invalid payload handling."""
        tz = dt.timezone.utc
        item = {
            "Id": "win-test-001",
            "Subject": "After Hours Sync",
            "Start": {"DateTime": "2026-10-18T18:00:00Z"},
            "End": {"DateTime": "2026-10-18T19:00:00Z"},
        }
        # Window that ends before this event starts
        w_early_start = dt.datetime(2026, 10, 18, 9, 0, tzinfo=tz)
        w_early_end = dt.datetime(2026, 10, 18, 17, 0, tzinfo=tz)
        self.assertIsNone(normalize_m365_rest_item(item, tz, w_early_start, w_early_end))

        # Window that starts after this event ends
        w_late_start = dt.datetime(2026, 10, 18, 20, 0, tzinfo=tz)
        w_late_end = dt.datetime(2026, 10, 18, 22, 0, tzinfo=tz)
        self.assertIsNone(normalize_m365_rest_item(item, tz, w_late_start, w_late_end))

        # Window containing the event
        w_contain_start = dt.datetime(2026, 10, 18, 12, 0, tzinfo=tz)
        w_contain_end = dt.datetime(2026, 10, 18, 23, 59, tzinfo=tz)
        res = normalize_m365_rest_item(item, tz, w_contain_start, w_contain_end)
        self.assertIsNotNone(res)

        # Invalid payloads
        self.assertIsNone(normalize_m365_rest_item(None, tz))  # type: ignore[arg-type]
        self.assertIsNone(normalize_m365_rest_item({}, tz))
        self.assertIsNone(normalize_m365_rest_item({"Start": {}}, tz))


class TestPrivateFiles(unittest.TestCase):
    def test_write_private_is_0600_and_replaces_a_wider_file(self) -> None:
        old = os.umask(0o022)
        try:
            with tempfile.TemporaryDirectory() as tmp:
                target = Path(tmp) / "cache" / "events.json"
                target.parent.mkdir()
                target.write_text("old")
                os.chmod(target, 0o644)
                write_private(target, '{"events": []}')
                self.assertEqual(target.read_text(), '{"events": []}')
                self.assertEqual(target.stat().st_mode & 0o777, 0o600)
                self.assertEqual(target.parent.stat().st_mode & 0o777, 0o700)
                # No temporary file stays behind.
                self.assertEqual([p.name for p in target.parent.iterdir()], ["events.json"])
        finally:
            os.umask(old)

    def test_private_dir_tightens_an_existing_directory(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp) / "panel"
            d.mkdir(mode=0o755)
            private_dir(d)
            self.assertEqual(d.stat().st_mode & 0o777, 0o700)

class TestReviewFixes(unittest.TestCase):
    UTC = dt.timezone.utc

    def window(self, y1, m1, d1, y2, m2, d2):
        return dt.datetime(y1, m1, d1, tzinfo=self.UTC), dt.datetime(y2, m2, d2, 23, 59, tzinfo=self.UTC)

    def test_redirect_to_unsafe_scheme_stays_plain_text(self) -> None:
        html = '<a href="https://www.google.com/url?q=file:///etc/passwd">Agenda</a>'
        plain, rich = _body(html, is_html=True)
        self.assertEqual(plain, "Agenda")
        self.assertNotIn("<a", rich)
        js = '<a href="https://eu.safelinks.protection.outlook.com/?url=javascript%3Aalert(1)">Go</a>'
        self.assertNotIn("<a", _body(js, is_html=True)[1])

    def test_lookalike_redirect_host_is_not_unwrapped(self) -> None:
        url = "https://evilgoogle.com/url?q=https://example.com"
        self.assertEqual(unwrap_redirect_url(url), url)
        self.assertEqual(unwrap_redirect_url("https://www.google.com/url?q=https://example.com"), "https://example.com")

    def test_ics_url_must_be_web(self) -> None:
        body, state = fetch_ics_text("file:///etc/passwd")
        self.assertEqual(body, "")
        self.assertTrue(state.startswith("error"))

    def test_m365_pages_follows_next_link_on_the_api_host_only(self) -> None:
        pages = {
            "https://outlook.office.com/api/v2.0/a": {"value": [1], "@odata.nextLink": "https://outlook.office.com/api/v2.0/b"},
            "https://outlook.office.com/api/v2.0/b": {"value": [2], "@odata.nextLink": "https://evil.example/c"},
        }
        got = [p["value"][0] for p in m365_pages(pages.__getitem__, "https://outlook.office.com/api/v2.0/a")]
        self.assertEqual(got, [1, 2])

    def test_recurrence_id_replaces_one_occurrence(self) -> None:
        ics = """BEGIN:VCALENDAR
BEGIN:VEVENT
UID:series-1
SUMMARY:Standup
DTSTART:20261019T090000Z
DTEND:20261019T091500Z
RRULE:FREQ=DAILY;COUNT=3
END:VEVENT
BEGIN:VEVENT
UID:series-1
RECURRENCE-ID:20261020T090000Z
SUMMARY:Standup (moved)
DTSTART:20261020T140000Z
DTEND:20261020T141500Z
END:VEVENT
END:VCALENDAR
"""
        events = parse_ics_events(ics, *self.window(2026, 10, 18, 2026, 10, 25))
        got = sorted((e["dateKey"], e["title"], e["startMs"]) for e in events)
        self.assertEqual([g[:2] for g in got], [
            ("2026-10-19", "Standup"), ("2026-10-20", "Standup (moved)"), ("2026-10-21", "Standup")])
        moved = int(dt.datetime(2026, 10, 20, 14, 0, tzinfo=self.UTC).timestamp() * 1000)
        self.assertEqual(got[1][2], moved)

    def test_cancelled_status_is_marked(self) -> None:
        ics = """BEGIN:VCALENDAR
BEGIN:VEVENT
UID:c-1
SUMMARY:Canceled: Review
STATUS:CANCELLED
DTSTART:20261020T090000Z
DTEND:20261020T100000Z
END:VEVENT
END:VCALENDAR
"""
        [ev] = parse_ics_events(ics, *self.window(2026, 10, 18, 2026, 10, 25))
        self.assertTrue(ev["isCancelled"])

    def test_monthly_by_position_and_yearly(self) -> None:
        ics = """BEGIN:VCALENDAR
BEGIN:VEVENT
UID:m-1
SUMMARY:All hands
DTSTART:20261013T090000Z
DTEND:20261013T100000Z
RRULE:FREQ=MONTHLY;BYDAY=2TU;COUNT=3
END:VEVENT
BEGIN:VEVENT
UID:m-2
SUMMARY:Month end
DTSTART:20261030T090000Z
DTEND:20261030T093000Z
RRULE:FREQ=MONTHLY;BYDAY=-1FR;COUNT=2
END:VEVENT
BEGIN:VEVENT
UID:y-1
SUMMARY:Anniversary
DTSTART;VALUE=DATE:20251105
DTEND;VALUE=DATE:20251106
RRULE:FREQ=YEARLY
END:VEVENT
END:VCALENDAR
"""
        events = parse_ics_events(ics, *self.window(2026, 10, 1, 2027, 1, 31))
        by = {}
        for e in events:
            by.setdefault(e["title"], []).append(e["dateKey"])
        self.assertEqual(by["All hands"], ["2026-10-13", "2026-11-10", "2026-12-08"])
        self.assertEqual(by["Month end"], ["2026-10-30", "2026-11-27"])
        self.assertEqual(by["Anniversary"], ["2026-11-05"])


class TestOldRecurringSeries(unittest.TestCase):
    """Review bug 1: the occurrence limit counted from DTSTART, so a series
    that started long ago showed no events in the window."""

    UTC = dt.timezone.utc

    def ics(self, rrule: str, start: str = "20250106T010000Z") -> str:
        return ("BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:s1\nSUMMARY:Standup\n"
                f"DTSTART:{start}\nDTEND:{start[:9]}011500Z\nRRULE:{rrule}\nEND:VEVENT\nEND:VCALENDAR\n")

    def window(self):
        start = dt.datetime(2026, 10, 1, tzinfo=self.UTC)
        return start, start + dt.timedelta(days=30)

    def test_weekday_series_from_2025_shows_in_window(self) -> None:
        events = _parse_ics_events(self.ics("FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"), *self.window())
        self.assertEqual(len(events), 22)  # the weekdays of 1–30 Oct 2026 (end exclusive of 31)

    def test_daily_series_from_2025(self) -> None:
        events = _parse_ics_events(self.ics("FREQ=DAILY"), *self.window())
        self.assertEqual(len(events), 30)

    def test_count_still_counts_from_dtstart(self) -> None:
        self.assertEqual(_parse_ics_events(self.ics("FREQ=DAILY;COUNT=10"), *self.window()), [])
        events = _parse_ics_events(self.ics("FREQ=DAILY;COUNT=10", start="20260925T010000Z"), *self.window())
        self.assertEqual(len(events), 4)  # 25–30 Sep are before the window; 1–4 Oct are in it

    def test_until_before_window(self) -> None:
        self.assertEqual(_parse_ics_events(self.ics("FREQ=DAILY;UNTIL=20260101T000000Z"), *self.window()), [])

    def test_monthly_series_from_2020(self) -> None:
        events = _parse_ics_events(self.ics("FREQ=MONTHLY;BYDAY=2TU", start="20200114T010000Z"), *self.window())
        starts = [dt.datetime.fromtimestamp(e["startMs"] / 1000, self.UTC).date() for e in events]
        self.assertEqual(starts, [dt.date(2026, 10, 13)])  # the 2nd Tuesday of October 2026


class TestSyncStateAndCaches(unittest.TestCase):
    def test_failed_ics_does_not_hide_live_m365(self) -> None:
        state = combine_sync_states("error: timed out", "live (M365)")
        self.assertTrue(state.startswith("live (M365)"))
        self.assertIn("error: timed out", state)
        self.assertEqual(combine_sync_states("unconfigured", "live (M365)"), "live (M365)")
        self.assertEqual(combine_sync_states("live", "live (M365)"), "live")
        self.assertEqual(combine_sync_states("error: x", ""), "error: x")

    def test_partial_sync_keeps_later_cached_events(self) -> None:
        fresh = [{"id": "a", "startMs": 100, "endMs": 110}, {"id": "b", "startMs": 200, "endMs": 210}]
        cached = [{"id": "a", "startMs": 100, "endMs": 110},
                  {"id": "gone", "startMs": 150, "endMs": 160},   # before the last fresh event: deleted
                  {"id": "later", "startMs": 900, "endMs": 910}]  # on a page that failed: kept
        self.assertEqual([e["id"] for e in merge_partial_m365(fresh, cached)], ["a", "b", "later"])

    def test_ics_cache_needs_the_same_url(self) -> None:
        import io
        body = "BEGIN:VCALENDAR\nEND:VCALENDAR\n"
        with tempfile.TemporaryDirectory() as tmp, patch.dict(os.environ, {"XDG_CACHE_HOME": tmp}):
            stream = io.BytesIO(body.encode())
            resp = MagicMock()
            resp.read.side_effect = stream.read
            resp.headers = {}
            resp.__enter__.return_value = resp
            with patch("urllib.request.urlopen", return_value=resp):
                self.assertEqual(_fetch_ics_text("https://a.example/cal.ics"), (body, "live"))
            with patch("urllib.request.urlopen", side_effect=OSError("offline")):
                text, state = _fetch_ics_text("https://a.example/cal.ics")
                self.assertEqual((text, state), (body, "cached (offline)"))
                # Another URL does not get the cache of the first one.
                self.assertEqual(_fetch_ics_text("https://b.example/cal.ics"), ("", "error: offline"))
            # No URL: the cache goes away, so its events go too.
            self.assertEqual(_fetch_ics_text(""), ("", "unconfigured"))
            self.assertEqual(list(Path(tmp).rglob("m365.ics*")), [])


class TestServeMode(unittest.TestCase):
    def test_answers_one_line_per_request(self) -> None:
        import io
        from scripts import m365_calendar as mod
        requests = io.StringIO('{"cmd": "sync", "icsUrl": "https://a.example/x.ics"}\n\n'
                               '{"cmd": "delete", "id": "local-1"}\nnot json\n{"cmd": "nope"}\n')
        out = io.StringIO()
        with patch.object(mod, "collect_payload", side_effect=lambda ics_url="": {"url": ics_url}) as collect, \
                patch.object(mod, "delete_local_event") as delete:
            self.assertEqual(mod.serve(requests, out), 0)
        answers = [json.loads(line) for line in out.getvalue().splitlines()]
        self.assertEqual(answers[0], {"url": "https://a.example/x.ics"})
        self.assertEqual(answers[1], {"url": ""})
        delete.assert_called_once_with("local-1")
        self.assertIn("error", answers[2])
        self.assertIn("unknown cmd", answers[3]["error"])
        self.assertEqual(collect.call_count, 2)

    def test_token_cache_reads_the_storage_once(self) -> None:
        from scripts import m365_calendar as mod
        future = int(__import__("time").time()) + 3600
        blob = json.dumps({"credentialType": "AccessToken", "expiresOn": future,
                           "target": "https://outlook.office.com/Calendars.ReadWrite", "secret": "tok"},
                          separators=(",", ":"))  # compact, as in the storage
        mod._session_cache.update(key=None, token="", expires=0)
        with patch.object(mod, "leveldb_key", return_value=(("000001.log", 1, 1),)), \
                patch.object(mod, "read_leveldb_strings", return_value=blob) as read:
            self.assertEqual(mod.get_omaoutlook_calendar_session(), "tok")
            self.assertEqual(mod.get_omaoutlook_calendar_session(), "tok")
            self.assertEqual(read.call_count, 1)
        # The storage changed: read it again.
        with patch.object(mod, "leveldb_key", return_value=(("000001.log", 2, 2),)), \
                patch.object(mod, "read_leveldb_strings", return_value=blob) as read:
            mod.get_omaoutlook_calendar_session()
            self.assertEqual(read.call_count, 1)
        # Signed-out negative lookup is also cached against the same key.
        with patch.object(mod, "leveldb_key", return_value=(("000001.log", 3, 3),)), \
                patch.object(mod, "read_leveldb_strings", return_value="") as read:
            self.assertEqual(mod.get_omaoutlook_calendar_session(), "")
            self.assertEqual(mod.get_omaoutlook_calendar_session(), "")
            self.assertEqual(read.call_count, 1)
        mod._session_cache.update(key=None, token="", expires=0)


class TestSecurityAndHardening(unittest.TestCase):
    UTC = dt.timezone.utc

    def test_valarm_does_not_overwrite_vevent_description_or_teams_url(self) -> None:
        ics = """BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:valarm-test
SUMMARY:Real Meeting
DTSTART:20261020T040000Z
DTEND:20261020T050000Z
DESCRIPTION:Join https://teams.microsoft.com/l/meetup-join/19%3areal
BEGIN:VALARM
TRIGGER:-PT15M
ACTION:DISPLAY
DESCRIPTION:REMINDER
SUMMARY:Alarm Title
END:VALARM
END:VEVENT
END:VCALENDAR
"""
        w_start = dt.datetime(2026, 10, 19, 0, 0, tzinfo=self.UTC)
        w_end = dt.datetime(2026, 10, 22, 0, 0, tzinfo=self.UTC)
        events = parse_ics_events(ics, w_start, w_end)
        self.assertEqual(len(events), 1)
        self.assertEqual(events[0]["title"], "Real Meeting")
        self.assertIn("meetup-join/19%3areal", events[0]["teamsUrl"])
        self.assertNotEqual(events[0]["description"], "REMINDER")

    def test_rest_iso_preserves_offset_and_independent_end_timezone(self) -> None:
        item = {
            "Id": "tz-1",
            "Subject": "Flight",
            "Start": {"DateTime": "2026-10-20T10:00:00.1234567+08:00", "TimeZone": "UTC"},
            "End": {"DateTime": "2026-10-20T14:00:00.0000000", "TimeZone": "Australia/Sydney"},
        }
        now = dt.datetime(2026, 10, 20, 0, 0, tzinfo=self.UTC)
        ev = normalize_m365_rest_item(item, self.UTC, now - dt.timedelta(days=1), now + dt.timedelta(days=2))
        self.assertIsNotNone(ev)
        # 10:00:00.123+08:00 is 02:00:00.123 UTC, NOT 10:00 UTC.
        self.assertEqual(ev["startMs"], int(dt.datetime(2026, 10, 20, 2, 0, tzinfo=self.UTC).timestamp() * 1000) + 123)
        # 14:00 Australia/Sydney in Oct (AEDT, UTC+11) is 03:00 UTC.
        self.assertEqual(ev["endMs"], int(dt.datetime(2026, 10, 20, 3, 0, tzinfo=self.UTC).timestamp() * 1000))

    def test_rrule_bysetpos_multi_byday_duration_until_and_invalid_bymonth(self) -> None:
        ics = """BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:last-biz-day
SUMMARY:Month End Close
DTSTART:20260930T090000Z
DURATION:PT1H
RRULE:FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;UNTIL=20261130
END:VEVENT
BEGIN:VEVENT
UID:bad-bymonth
SUMMARY:Broken Rule
DTSTART:20261001T090000Z
DTEND:20261001T100000Z
RRULE:FREQ=YEARLY;BYMONTH=13
END:VEVENT
END:VCALENDAR
"""
        w_start = dt.datetime(2026, 10, 1, 0, 0, tzinfo=self.UTC)
        w_end = dt.datetime(2026, 12, 5, 0, 0, tzinfo=self.UTC)
        events = parse_ics_events(ics, w_start, w_end)
        close_events = [e for e in events if e["title"] == "Month End Close"]
        dates = [dt.datetime.fromtimestamp(e["startMs"] / 1000, self.UTC).date() for e in close_events]
        # Oct 30 (Fri) and Nov 30 (Mon) — exactly 1 per month, including date-only UNTIL day!
        self.assertEqual(dates, [dt.date(2026, 10, 30), dt.date(2026, 11, 30)])
        self.assertEqual(close_events[0]["endMs"] - close_events[0]["startMs"], 3600 * 1000)

    def test_unescape_and_html_sanitizer_hardening(self) -> None:
        from scripts import m365_calendar as mod
        self.assertEqual(mod.unescape_ics_text(r"C:\\new_folder\nLine 2"), "C:\\new_folder\nLine 2")
        # Sentinel injection, <head> link leak, newline in href, and unclosed <a>.
        html_body = (
            '<head><a href="https://evil.example/head">HeadLink</a></head>'
            '<p>Prefix \x000\x00 <a href="https://good.example/a">Good</a> '
            '<a href="https://bad.example/x&#10;y">BadHref</a> '
            '<a href="https://unclosed.example">Open</p><p>Still here</p>'
        )
        plain, rich = body_from_source(html_body, is_html=True)
        self.assertNotIn("evil.example", rich)
        self.assertNotIn("bad.example", rich)
        self.assertIn("https://good.example/a", rich)
        self.assertEqual(rich.count("https://good.example/a"), 1)
        self.assertIn("Still here", plain)
        self.assertIn("Still here", rich)

    def test_ics_url_validation_and_redirect_blocking(self) -> None:
        import io
        import urllib.error
        import urllib.request
        from scripts import m365_calendar as mod
        self.assertEqual(mod.validate_ics_url("http://example.com/a.ics")[0], "")
        self.assertEqual(mod.validate_ics_url("https://127.0.0.1/a.ics")[0], "")
        self.assertEqual(mod.validate_ics_url("https://localhost/a.ics")[0], "")
        self.assertEqual(mod.validate_ics_url("https://example.com/a\n.ics")[0], "")
        self.assertEqual(mod.validate_ics_url("webcal://example.com/a.ics")[0], "https://example.com/a.ics")

        req = urllib.request.Request("https://outlook.office.com/api/v2.0/me/events",
                                     headers={"Authorization": "Bearer secret"})
        with self.assertRaises(urllib.error.HTTPError):
            mod._NoRedirectHandler().redirect_request(req, None, 302, "Found", {}, "https://evil.example/")

        with self.assertRaises(ValueError):
            mod._read_bounded(io.BytesIO(b"x" * 100), max_bytes=50, deadline=__import__("time").monotonic() + 5)


if __name__ == "__main__":
    unittest.main()
