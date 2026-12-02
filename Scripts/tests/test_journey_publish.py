#!/usr/bin/env python3
"""Tests for `Scripts/journey_publish.py` — the contracts the app trusts.

    $ python3 Scripts/tests/test_journey_publish.py        # or: python3 -m unittest discover Scripts/tests

No pytest on this machine, so plain unittest. Every fixture is written into a temp directory; the
repo tree is never touched.
"""

from __future__ import annotations

import argparse
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import journey_publish as jp  # noqa: E402

HTML = """<!doctype html><html><head><meta charset="utf-8">
<title>Fixture journey</title></head><body><h1>Hi</h1>
<a href="https://kwiksher.com">a link is prose</a></body></html>"""

META = {
    "schemaVersion": 1,
    "id": "2026-01-01",
    "date": "2026-01-01",
    "title": "Fixture journey",
    "subtitle": "",
    "publishedAt": "2026-01-01T00:00:00Z",
    "language": "en",
    "free": True,
    "tags": [],
    "files": {"html": {"bytes": 10, "sha256": "0" * 64}},
}

CATALOG = {
    "schemaVersion": 1,
    "generatedAt": "2026-01-01T00:00:00Z",
    "latest": "2026-01-01",
    "baseUrl": "http://127.0.0.1:8088/v1",
    "journeys": [
        {
            "id": "2026-01-01",
            "date": "2026-01-01",
            "title": "Fixture journey",
            "subtitle": "",
            "publishedAt": "2026-01-01T00:00:00Z",
            "free": True,
            "files": {
                "meta": {"path": "journeys/2026-01-01/meta.json", "bytes": 10, "sha256": "0" * 64},
                "html": {"path": "journeys/2026-01-01/journey.html", "bytes": 10, "sha256": "0" * 64},
            },
        }
    ],
}


def clone(payload):
    return json.loads(json.dumps(payload))


def options(**overrides):
    base = dict(id=None, date=None, title=None, subtitle="", published_at=None, language="en",
                duration=None, free=False, tags=[], latest=None,
                base_url="http://127.0.0.1:8088/v1", force=False)
    base.update(overrides)
    return argparse.Namespace(**base)


class MetaTests(unittest.TestCase):
    def test_valid_meta_round_trips(self):
        meta = jp.Meta.from_json(clone(META), "meta")
        self.assertEqual(meta.id, "2026-01-01")
        self.assertEqual(jp.Meta.from_json(meta.to_json(), "meta").to_json(), meta.to_json())

    def test_missing_title_is_a_fault(self):
        raw = clone(META)
        raw["title"] = "  "
        with self.assertRaises(jp.JourneyError) as caught:
            jp.Meta.from_json(raw, "meta")
        self.assertIn("title is empty", " ".join(caught.exception.faults))

    def test_bad_date_is_a_fault(self):
        raw = clone(META)
        raw["date"] = "2026-13-01"
        with self.assertRaises(jp.JourneyError) as caught:
            jp.Meta.from_json(raw, "meta")
        self.assertIn("not an ISO date", " ".join(caught.exception.faults))

    def test_id_date_mismatch_is_a_fault(self):
        raw = clone(META)
        raw["date"] = "2026-02-01"
        with self.assertRaises(jp.JourneyError) as caught:
            jp.Meta.from_json(raw, "meta")
        self.assertIn("does not start with date", " ".join(caught.exception.faults))

    def test_html_role_is_mandatory(self):
        raw = clone(META)
        raw["files"] = {"mp4": {"bytes": 5, "sha256": "0" * 64}}
        with self.assertRaises(jp.JourneyError) as caught:
            jp.Meta.from_json(raw, "meta")
        self.assertIn("'html' is mandatory", " ".join(caught.exception.faults))

    def test_zero_byte_role_is_a_fault(self):
        raw = clone(META)
        raw["files"]["html"]["bytes"] = 0
        with self.assertRaises(jp.JourneyError) as caught:
            jp.Meta.from_json(raw, "meta")
        self.assertIn("positive integer 'bytes'", " ".join(caught.exception.faults))

    def test_short_sha_is_a_fault(self):
        raw = clone(META)
        raw["files"]["html"]["sha256"] = "abc"
        with self.assertRaises(jp.JourneyError) as caught:
            jp.Meta.from_json(raw, "meta")
        self.assertIn("64-hex", " ".join(caught.exception.faults))


class CatalogTests(unittest.TestCase):
    def test_valid_catalog_round_trips(self):
        catalog = jp.Catalog.from_json(clone(CATALOG), "catalog")
        self.assertEqual(catalog.latest, "2026-01-01")
        self.assertEqual(jp.Catalog.from_json(catalog.to_json(), "catalog").to_json(),
                         catalog.to_json())

    def test_duplicate_id_is_a_fault(self):
        raw = clone(CATALOG)
        raw["journeys"].append(clone(CATALOG["journeys"][0]))
        with self.assertRaises(jp.JourneyError) as caught:
            jp.Catalog.from_json(raw, "catalog")
        self.assertIn("duplicate id '2026-01-01'", " ".join(caught.exception.faults))

    def test_latest_must_exist(self):
        raw = clone(CATALOG)
        raw["latest"] = "2026-05-05"
        with self.assertRaises(jp.JourneyError) as caught:
            jp.Catalog.from_json(raw, "catalog")
        self.assertIn("is not in journeys", " ".join(caught.exception.faults))

    def test_latest_must_be_free(self):
        raw = clone(CATALOG)
        raw["journeys"][0]["free"] = False
        with self.assertRaises(jp.JourneyError) as caught:
            jp.Catalog.from_json(raw, "catalog")
        self.assertIn("must be free", " ".join(caught.exception.faults))

    def test_unsorted_rows_are_a_fault(self):
        raw = clone(CATALOG)
        second = clone(CATALOG["journeys"][0])
        second["id"] = second["date"] = "2027-03-01"
        for role, ref in second["files"].items():
            ref["path"] = ref["path"].replace("2026-01-01", "2027-03-01")
        raw["journeys"].append(second)  # appended, not sorted → newest must come first
        with self.assertRaises(jp.JourneyError) as caught:
            jp.Catalog.from_json(raw, "catalog")
        self.assertIn("not sorted", " ".join(caught.exception.faults))

    def test_thumb_must_live_outside_journeys(self):
        raw = clone(CATALOG)
        raw["journeys"][0]["files"]["thumb"] = {
            "path": "journeys/2026-01-01/thumb.jpg", "bytes": 5, "sha256": "0" * 64}
        with self.assertRaises(jp.JourneyError) as caught:
            jp.Catalog.from_json(raw, "catalog")
        self.assertIn("thumb must live under thumbs/", " ".join(caught.exception.faults))


class SelfContainedTests(unittest.TestCase):
    def faults_for(self, html: str) -> list[str]:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "journey.html"
            path.write_text(html, encoding="utf-8")
            return jp.self_contained_faults(path)

    def test_remote_script_is_refused(self):
        faults = self.faults_for('<html><head><script src="https://cdn.example.com/a.js"></script>'
                                 '</head><body></body></html>')
        self.assertEqual(len(faults), 1)
        self.assertIn("remote asset", faults[0])

    def test_protocol_relative_image_is_refused(self):
        faults = self.faults_for('<html><body><img src="//cdn.example.com/a.png"></body></html>')
        self.assertEqual(len(faults), 1)

    def test_remote_css_url_is_refused(self):
        faults = self.faults_for('<html><head><style>body{background:url(https://x/a.png)}'
                                 '</style></head></html>')
        self.assertEqual(len(faults), 1)
        self.assertIn("remote url()", faults[0])

    def test_anchor_and_data_uri_are_fine(self):
        html = ('<html><body><a href="https://kwiksher.com">x</a>'
                '<img src="data:image/png;base64,AAAA"></body></html>')
        self.assertEqual(self.faults_for(html), [])


class PackageTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.src = self.root / "2026-01-01"
        self.src.mkdir()
        (self.src / "journey.html").write_text(HTML, encoding="utf-8")

    def tearDown(self):
        self.tmp.cleanup()

    def test_package_writes_meta_and_catalog(self):
        result = jp.package(self.src, self.root / "out", options())
        self.assertEqual(result["id"], "2026-01-01")
        out = self.root / "out"
        meta = json.loads((out / "journeys/2026-01-01/meta.json").read_text())
        catalog = json.loads((out / "catalog.json").read_text())
        self.assertEqual(meta["title"], "Fixture journey")
        self.assertEqual(catalog["latest"], "2026-01-01")
        self.assertEqual(catalog["journeys"][0]["files"]["html"]["bytes"],
                         (out / "journeys/2026-01-01/journey.html").stat().st_size)
        self.assertEqual(jp.check_tree(out), [])

    def test_empty_html_is_refused(self):
        (self.src / "journey.html").write_text("", encoding="utf-8")
        with self.assertRaises(jp.JourneyError) as caught:
            jp.package(self.src, self.root / "out", options())
        self.assertIn("empty file", " ".join(caught.exception.faults))

    def test_missing_html_is_refused(self):
        (self.src / "journey.html").unlink()
        with self.assertRaises(jp.JourneyError) as caught:
            jp.package(self.src, self.root / "out", options())
        self.assertIn("journey.html is required", " ".join(caught.exception.faults))

    def test_remote_asset_is_refused_before_copying(self):
        (self.src / "journey.html").write_text(
            '<html><head><title>Remote</title>'
            '<script src="https://cdn.example.com/a.js"></script></head></html>',
            encoding="utf-8")
        with self.assertRaises(jp.JourneyError) as caught:
            jp.package(self.src, self.root / "out", options())
        self.assertIn("remote asset", " ".join(caught.exception.faults))
        self.assertFalse((self.root / "out/journeys/2026-01-01/journey.html").exists())

    def test_repackage_with_new_bytes_is_refused_unless_forced(self):
        jp.package(self.src, self.root / "out", options())
        (self.src / "journey.html").write_text(HTML.replace("Hi", "Hello"), encoding="utf-8")
        with self.assertRaises(jp.JourneyError) as caught:
            jp.package(self.src, self.root / "out", options())
        self.assertIn("media never overwrites a path", " ".join(caught.exception.faults))
        result = jp.package(self.src, self.root / "out", options(force=True))
        self.assertEqual(result["id"], "2026-01-01")

    def test_two_journeys_sort_and_latest_wins(self):
        jp.package(self.src, self.root / "out", options())
        older = self.root / "2025-12-01"
        older.mkdir()
        (older / "journey.html").write_text(HTML.replace("Fixture", "Older"), encoding="utf-8")
        jp.package(older, self.root / "out", options())
        catalog = json.loads((self.root / "out/catalog.json").read_text())
        self.assertEqual([row["id"] for row in catalog["journeys"]], ["2026-01-01", "2025-12-01"])
        self.assertEqual(catalog["latest"], "2026-01-01")
        self.assertTrue(catalog["journeys"][0]["free"])
        self.assertFalse(catalog["journeys"][1]["free"])  # only the latest is free by definition

    def test_pinned_latest(self):
        jp.package(self.src, self.root / "out", options())
        older = self.root / "2025-12-01"
        older.mkdir()
        (older / "journey.html").write_text(HTML, encoding="utf-8")
        jp.package(older, self.root / "out", options(latest="2025-12-01"))
        catalog = json.loads((self.root / "out/catalog.json").read_text())
        self.assertEqual(catalog["latest"], "2025-12-01")
        free = {row["id"]: row["free"] for row in catalog["journeys"]}
        self.assertEqual(free, {"2026-01-01": False, "2025-12-01": True})


class CheckTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        src = self.root / "src/2026-01-01"
        src.mkdir(parents=True)
        (src / "journey.html").write_text(HTML, encoding="utf-8")
        self.out = self.root / "out"
        jp.package(src, self.out, options())

    def tearDown(self):
        self.tmp.cleanup()

    def test_missing_catalog(self):
        faults = jp.check_tree(self.root / "nowhere")
        self.assertEqual(len(faults), 1)
        self.assertIn("missing", faults[0])

    def test_tampered_html_is_caught(self):
        path = self.out / "journeys/2026-01-01/journey.html"
        path.write_text(path.read_text() + "<!-- x -->", encoding="utf-8")
        faults = jp.check_tree(self.out)
        self.assertTrue(any("bytes, catalog says" in fault for fault in faults), faults)

    def test_missing_media_is_caught(self):
        (self.out / "journeys/2026-01-01/journey.html").unlink()
        faults = jp.check_tree(self.out)
        self.assertTrue(any("file missing" in fault for fault in faults), faults)

    def test_upload_needs_environment(self):
        import os
        saved = {key: os.environ.pop(key, None)
                 for key in ("JOURNEY_RCLONE_REMOTE", "JOURNEY_R2_BUCKET")}
        try:
            self.assertEqual(jp.upload(self.out, dry_run=True), 2)
        finally:
            for key, value in saved.items():
                if value is not None:
                    os.environ[key] = value

    def test_upload_dry_run_prints_commands_and_sends_nothing(self):
        import contextlib
        import io
        import os
        os.environ["JOURNEY_RCLONE_REMOTE"] = "spike-remote"
        os.environ["JOURNEY_R2_BUCKET"] = "spike-bucket"
        buffer = io.StringIO()
        try:
            with contextlib.redirect_stdout(buffer):
                self.assertEqual(jp.upload(self.out, dry_run=True), 0)
        finally:
            os.environ.pop("JOURNEY_RCLONE_REMOTE", None)
            os.environ.pop("JOURNEY_R2_BUCKET", None)
        printed = buffer.getvalue()
        self.assertIn("rclone copy --immutable", printed)
        self.assertIn("spike-remote:spike-bucket/journeys", printed)
        self.assertIn("catalog.json", printed)
        self.assertIn("dry run", printed)


if __name__ == "__main__":
    unittest.main(verbosity=2)
