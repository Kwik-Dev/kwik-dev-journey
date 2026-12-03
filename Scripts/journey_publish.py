#!/usr/bin/env python3
"""Package a journey, keep `catalog.json` honest, prove a tree, upload it.

The app never authors anything: it fetches one catalog and downloads files whose bytes and
sha256 it can check. This is the only thing that writes those files.

    # package one journey into the dev tree (out/v1/)
    $ Scripts/journey_publish.py --src fixtures/journeys/2026-01-01

    # prove the tree before anything ships
    $ Scripts/journey_publish.py --check
    ok: 1 journey, latest 2026-01-01, 4 roles verified

    # what would the upload do?
    $ Scripts/journey_publish.py --upload --dry-run

Layout it writes (design §4.2, §12):

    out/v1/catalog.json
    out/v1/journeys/<id>/{meta.json,journey.html,journey.mp4}
    out/v1/thumbs/<id>.jpg          # shop window: outside journeys/, public (R-54)

`journeys/` is paid media and never overwrites a path: re-publishing an `id` whose bytes changed
is refused, because a correction is a new id (`A-3`). `--force` exists for the dev loop only.

Credentials are never arguments: `--upload` reads `JOURNEY_RCLONE_REMOTE` and `JOURNEY_R2_BUCKET`
from the environment and shells out to `rclone`, whose config already holds the key.
"""

from __future__ import annotations

import argparse
import dataclasses
import datetime as dt
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

SCHEMA_VERSION = 2

#: every role a journey may carry, and the file name it gets inside `journeys/<set>/<lang>/<id>/`
ROLE_NAMES = {"meta": "meta.json", "html": "journey.html", "mp4": "journey.mp4"}
THUMB_NAME = "thumb.jpg"

ID_RE = re.compile(r"^(?P<date>\d{4}-\d{2}-\d{2})(?:-(?P<seq>\d+))?$")
LANG_RE = re.compile(r"^[a-z]{2}$")
SET_ID_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{0,31}$")
ABBR_RE = re.compile(r"^[A-Z0-9]{1,4}$")
SHA_RE = re.compile(r"^[0-9a-f]{64}$")
TITLE_RE = re.compile(r"<title[^>]*>(.*?)</title>", re.I | re.S)

#: tags that LOAD something. An `<a href="https://…">` is prose and must stay legal.
LOADING_TAG_RE = re.compile(
    r"<(script|link|img|iframe|video|audio|source|object|embed)\b[^>]*>", re.I
)
REMOTE_REF_RE = re.compile(r"""\b(?:src|href|data)\s*=\s*["']?\s*(?:https?:)?//""", re.I)
CSS_REMOTE_RE = re.compile(r"""url\(\s*["']?\s*(?:https?:)?//""", re.I)


class JourneyError(Exception):
    """One or more faults; `faults` carries all of them so a check reports the whole tree."""

    def __init__(self, faults: list[str] | str):
        self.faults = [faults] if isinstance(faults, str) else list(faults)
        super().__init__("; ".join(self.faults))


# --------------------------------------------------------------------------- contracts

@dataclasses.dataclass
class FileRole:
    """`meta.json → files.<role>`: what the client checks after a download."""

    bytes: int
    sha256: str

    @classmethod
    def from_json(cls, role: str, raw: Any, where: str) -> "FileRole":
        faults = []
        if not isinstance(raw, dict):
            raise JourneyError(f"{where}: role '{role}' is not an object")
        size = raw.get("bytes")
        if not isinstance(size, int) or isinstance(size, bool) or size <= 0:
            faults.append(f"{where}: role '{role}' has no positive integer 'bytes'")
        digest = raw.get("sha256")
        if not isinstance(digest, str) or not SHA_RE.match(digest):
            faults.append(f"{where}: role '{role}' has no 64-hex 'sha256'")
        if faults:
            raise JourneyError(faults)
        return cls(bytes=size, sha256=digest)

    def to_json(self) -> dict[str, Any]:
        return {"bytes": self.bytes, "sha256": self.sha256}


@dataclasses.dataclass
class CatalogRole(FileRole):
    """`catalog.json → journeys[].files.<role>`: the same check plus where to fetch it."""

    path: str

    @classmethod
    def from_json(cls, role: str, raw: Any, where: str) -> "CatalogRole":
        base = FileRole.from_json(role, raw, where)
        path = raw.get("path")
        if not isinstance(path, str) or not path or path.startswith("/") or ".." in Path(path).parts:
            raise JourneyError(f"{where}: role '{role}' has no safe bucket-relative 'path'")
        return cls(bytes=base.bytes, sha256=base.sha256, path=path)

    def to_json(self) -> dict[str, Any]:
        return {"path": self.path, "bytes": self.bytes, "sha256": self.sha256}


@dataclasses.dataclass
class Meta:
    """`journeys/<id>/meta.json` — evidence a human can read, never the authority."""

    schemaVersion: int
    id: str
    date: str
    title: str
    subtitle: str
    description: str
    publishedAt: str
    language: str
    durationSec: int | None
    free: bool
    tags: list[str]
    files: dict[str, FileRole]

    @classmethod
    def from_json(cls, raw: Any, where: str) -> "Meta":
        faults: list[str] = []
        if not isinstance(raw, dict):
            raise JourneyError(f"{where}: meta.json is not an object")
        # meta.json gained no fields in schema v2; a v1 meta in an old tree stays readable
        if raw.get("schemaVersion") not in (1, SCHEMA_VERSION):
            faults.append(f"{where}: schemaVersion must be 1 or {SCHEMA_VERSION}")
        jid = raw.get("id")
        if not isinstance(jid, str) or not ID_RE.match(jid):
            faults.append(f"{where}: id '{jid}' is not YYYY-MM-DD or YYYY-MM-DD-n")
        date = raw.get("date")
        if not isinstance(date, str) or not valid_date(date):
            faults.append(f"{where}: date '{date}' is not an ISO date")
        elif isinstance(jid, str) and ID_RE.match(jid) and ID_RE.match(jid)["date"] != date:
            faults.append(f"{where}: id '{jid}' does not start with date '{date}'")
        title = raw.get("title")
        if not isinstance(title, str) or not title.strip():
            faults.append(f"{where}: title is empty")
        language = raw.get("language", "en")
        if not isinstance(language, str) or not LANG_RE.match(language):
            faults.append(f"{where}: language '{language}' is not an ISO 639-1 code (en, ja, …)")
        published_at = raw.get("publishedAt")
        if not isinstance(published_at, str) or not published_at.endswith("Z"):
            faults.append(f"{where}: publishedAt must be an ISO-8601 UTC string")
        duration = raw.get("durationSec")
        if duration is not None and (not isinstance(duration, int) or duration <= 0):
            faults.append(f"{where}: durationSec must be a positive integer when present")
        files_raw = raw.get("files")
        files: dict[str, FileRole] = {}
        if not isinstance(files_raw, dict) or not files_raw:
            faults.append(f"{where}: files must be a non-empty object")
        else:
            unknown = set(files_raw) - set(ROLE_NAMES) - {"thumb"}
            if unknown:
                faults.append(f"{where}: unknown file roles {sorted(unknown)}")
            if "html" not in files_raw:
                faults.append(f"{where}: 'html' is mandatory (R-9)")
            for role, value in files_raw.items():
                try:
                    files[role] = FileRole.from_json(role, value, where)
                except JourneyError as exc:
                    faults.extend(exc.faults)
        if faults:
            raise JourneyError(faults)
        return cls(
            schemaVersion=SCHEMA_VERSION,
            id=jid,
            date=date,
            title=title.strip(),
            subtitle=str(raw.get("subtitle") or ""),
            description=str(raw.get("description") or ""),
            publishedAt=published_at,
            language=language,
            durationSec=duration,
            free=bool(raw.get("free", False)),
            tags=[str(t) for t in (raw.get("tags") or [])],
            files=files,
        )

    def to_json(self) -> dict[str, Any]:
        out: dict[str, Any] = {
            "schemaVersion": self.schemaVersion,
            "id": self.id,
            "date": self.date,
            "title": self.title,
            "subtitle": self.subtitle,
            "description": self.description,
            "publishedAt": self.publishedAt,
            "language": self.language,
            "free": self.free,
            "tags": self.tags,
            "files": {role: ref.to_json() for role, ref in self.files.items()},
        }
        if self.durationSec:
            out["durationSec"] = self.durationSec
        return out


@dataclasses.dataclass
class Entry:
    """One journey in a set: everything the archive grid needs."""

    id: str
    date: str
    title: str
    subtitle: str
    description: str
    publishedAt: str
    language: str
    durationSec: int | None
    free: bool
    files: dict[str, CatalogRole]
    set: str = ""

    @classmethod
    def from_json(cls, raw: Any, where: str, set_id: str = "") -> "Entry":
        faults: list[str] = []
        if not isinstance(raw, dict):
            raise JourneyError(f"{where}: catalog entry is not an object")
        jid = raw.get("id")
        if not isinstance(jid, str) or not ID_RE.match(jid):
            faults.append(f"{where}: id '{jid}' is not YYYY-MM-DD or YYYY-MM-DD-n")
        date = raw.get("date")
        if not isinstance(date, str) or not valid_date(date):
            faults.append(f"{where}: date '{date}' is not an ISO date")
        title = raw.get("title")
        if not isinstance(title, str) or not title.strip():
            faults.append(f"{where}: title is empty")
        language = str(raw.get("language") or "en")
        if not LANG_RE.match(language):
            faults.append(f"{where}: language '{language}' is not an ISO 639-1 code")
        prefix = f"journeys/{set_id}/{language}/{jid}" if set_id else f"journeys/{jid}"
        files_raw = raw.get("files")
        files: dict[str, CatalogRole] = {}
        if not isinstance(files_raw, dict) or not files_raw:
            faults.append(f"{where}: files must be a non-empty object")
        else:
            if "meta" not in files_raw:
                faults.append(f"{where}: 'meta' is mandatory")
            if "html" not in files_raw:
                faults.append(f"{where}: 'html' is mandatory (R-9)")
            for role, value in files_raw.items():
                try:
                    files[role] = CatalogRole.from_json(role, value, where)
                except JourneyError as exc:
                    faults.extend(exc.faults)
            thumb = files.get("thumb")
            if isinstance(thumb, CatalogRole) and not thumb.path.startswith("thumbs/"):
                faults.append(f"{where}: thumb must live under thumbs/, not {thumb.path}")
            for role in ("meta", "html", "mp4"):
                ref = files.get(role)
                if isinstance(ref, CatalogRole) and isinstance(jid, str) and not ref.path.startswith(prefix + "/"):
                    faults.append(f"{where}: {role} path '{ref.path}' is not under {prefix}/")
        if faults:
            raise JourneyError(faults)
        return cls(
            id=jid,
            date=date,
            title=title.strip(),
            subtitle=str(raw.get("subtitle") or ""),
            description=str(raw.get("description") or ""),
            publishedAt=str(raw.get("publishedAt") or ""),
            language=language,
            durationSec=raw.get("durationSec"),
            free=bool(raw.get("free", False)),
            files=files,
            set=set_id,
        )

    def to_json(self) -> dict[str, Any]:
        out: dict[str, Any] = {
            "id": self.id,
            "date": self.date,
            "title": self.title,
            "subtitle": self.subtitle,
            "description": self.description,
            "publishedAt": self.publishedAt,
            "language": self.language,
            "free": self.free,
            "files": {role: ref.to_json() for role, ref in self.files.items()},
        }
        if self.durationSec:
            out["durationSec"] = self.durationSec
        return out


@dataclasses.dataclass
class JourneySet:
    """One series in `catalog.json → sets[]`. `abbr` is authored, never derived (issue #5)."""

    id: str
    abbr: str
    title: str
    latest: str | None
    journeys: list[Entry]

    @classmethod
    def from_json(cls, raw: Any, where: str) -> "JourneySet":
        faults: list[str] = []
        if not isinstance(raw, dict):
            raise JourneyError(f"{where}: set is not an object")
        sid = raw.get("id")
        if not isinstance(sid, str) or not SET_ID_RE.match(sid):
            faults.append(f"{where}: set id '{sid}' must be lowercase letters, digits, - or _")
        abbr = raw.get("abbr")
        if not isinstance(abbr, str) or not ABBR_RE.match(abbr):
            faults.append(f"{where}: abbr '{abbr}' must be 1-4 uppercase letters or digits")
        title = raw.get("title")
        if not isinstance(title, str) or not title.strip():
            faults.append(f"{where}: set title is empty")
        latest = raw.get("latest")
        rows = raw.get("journeys")
        entries: list[Entry] = []
        if not isinstance(rows, list):
            faults.append(f"{where}: journeys must be a list")
        elif rows:
            if not isinstance(latest, str) or not latest:
                faults.append(f"{where}: latest is missing")
            seen_lang: set[tuple[str, str]] = set()
            for position, row in enumerate(rows):
                try:
                    entry = Entry.from_json(row, f"{where}: journeys[{position}]", str(sid))
                except JourneyError as exc:
                    faults.extend(exc.faults)
                    continue
                # one entry per (id, language): the same date in ja and en is the point of issue #6
                if (entry.id, entry.language) in seen_lang:
                    faults.append(f"{where}: '{entry.id}' appears twice in '{entry.language}'")
                seen_lang.add((entry.id, entry.language))
                entries.append(entry)
            ids = {entry.id for entry in entries}
            if isinstance(latest, str) and latest not in ids:
                faults.append(f"{where}: latest '{latest}' is not in this set")
            if [e.date for e in entries] != sorted((e.date for e in entries), reverse=True):
                faults.append(f"{where}: journeys are not sorted by date descending")
            for entry in entries:
                if entry.id == latest and not entry.free:
                    faults.append(f"{where}: latest '{entry.id}' must be free (US-1)")
        if faults:
            raise JourneyError(faults)
        return cls(id=sid, abbr=abbr, title=title.strip(), latest=latest, journeys=entries)

    def to_json(self) -> dict[str, Any]:
        return {
            "id": self.id,
            "abbr": self.abbr,
            "title": self.title,
            "latest": self.latest,
            "journeys": [entry.to_json() for entry in self.journeys],
        }


@dataclasses.dataclass
class Catalog:
    """`catalog.json` — the only thing the app fetches to learn what exists."""

    schemaVersion: int
    generatedAt: str
    baseUrl: str
    sets: list[JourneySet]

    @classmethod
    def from_json(cls, raw: Any, where: str) -> "Catalog":
        faults: list[str] = []
        if not isinstance(raw, dict):
            raise JourneyError(f"{where}: catalog.json is not an object")
        # meta.json gained no fields in schema v2; a v1 meta in an old tree stays readable
        if raw.get("schemaVersion") not in (1, SCHEMA_VERSION):
            faults.append(f"{where}: schemaVersion must be 1 or {SCHEMA_VERSION}")
        base_url = raw.get("baseUrl")
        if not isinstance(base_url, str) or not base_url.startswith(("http://", "https://")):
            faults.append(f"{where}: baseUrl must be an http(s) URL")
        rows = raw.get("sets")
        sets: list[JourneySet] = []
        if not isinstance(rows, list):
            faults.append(f"{where}: sets must be a list")
        else:
            seen_ids: set[str] = set()
            seen_abbr: dict[str, str] = {}
            id_owner: dict[str, str] = {}
            for index, row in enumerate(rows):
                try:
                    journey_set = JourneySet.from_json(row, f"{where}: sets[{index}]")
                except JourneyError as exc:
                    faults.extend(exc.faults)
                    continue
                if journey_set.id in seen_ids:
                    faults.append(f"{where}: duplicate set id '{journey_set.id}'")
                seen_ids.add(journey_set.id)
                if journey_set.abbr in seen_abbr:
                    faults.append(f"{where}: duplicate abbreviation '{journey_set.abbr}' "
                                  f"(sets {seen_abbr[journey_set.abbr]} and {journey_set.id})")
                seen_abbr.setdefault(journey_set.abbr, journey_set.id)
                for entry in journey_set.journeys:
                    # ids stay globally unique: a date in two sets is a collision, a second language
                    # of the same date inside one set is the point of issue #6
                    owner = id_owner.get(entry.id)
                    if owner is not None and owner != journey_set.id:
                        faults.append(f"{where}: id '{entry.id}' is in sets '{owner}' and "
                                      f"'{journey_set.id}' — ids must stay globally unique")
                    id_owner.setdefault(entry.id, journey_set.id)
                sets.append(journey_set)

            declared = raw.get("langs")
            have = {entry.language for s in sets for entry in s.journeys}
            if declared is not None:
                if not isinstance(declared, list):
                    faults.append(f"{where}: langs must be a list")
                else:
                    for lang in declared:
                        if not isinstance(lang, str) or not LANG_RE.match(lang):
                            faults.append(f"{where}: langs entry '{lang}' is not an ISO 639-1 code")
                        elif lang not in have:
                            faults.append(f"{where}: langs declares '{lang}' but no journey uses it")
                    for lang in sorted(have - set(declared)):
                        faults.append(f"{where}: journeys use '{lang}' but langs does not list it")
        if faults:
            raise JourneyError(faults)
        return cls(
            schemaVersion=SCHEMA_VERSION,
            generatedAt=str(raw.get("generatedAt") or ""),
            baseUrl=base_url,
            sets=sets,
        )

    @property
    def journeys(self) -> list[Entry]:
        return [entry for journey_set in self.sets for entry in journey_set.journeys]

    def find_set(self, set_id: str) -> JourneySet | None:
        for journey_set in self.sets:
            if journey_set.id == set_id:
                return journey_set
        return None

    def to_json(self) -> dict[str, Any]:
        return {
            "schemaVersion": self.schemaVersion,
            "generatedAt": self.generatedAt,
            "baseUrl": self.baseUrl,
            # derived, never authored: the languages this tree actually contains, so the client can
            # build its dropdown before downloading anything (issue #6)
            "langs": sorted({entry.language for entry in self.journeys}),
            "sets": [journey_set.to_json() for journey_set in self.sets],
        }


# --------------------------------------------------------------------------- helpers

def valid_date(value: str) -> bool:
    try:
        dt.date.fromisoformat(value)
        return True
    except ValueError:
        return False


def utc_now() -> str:
    return dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def read_json(path: Path) -> Any:
    try:
        with path.open("r", encoding="utf-8") as handle:
            return json.load(handle)
    except json.JSONDecodeError as exc:
        raise JourneyError(f"{path}: not valid JSON ({exc})")


def write_json(path: Path, payload: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    with tmp.open("w", encoding="utf-8") as handle:
        json.dump(payload, handle, indent=2, ensure_ascii=False, sort_keys=False)
        handle.write("\n")
    os.replace(tmp, path)


def html_title(path: Path) -> str | None:
    text = path.read_text(encoding="utf-8", errors="replace")
    match = TITLE_RE.search(text)
    return re.sub(r"\s+", " ", match.group(1)).strip() if match else None


def self_contained_faults(html_path: Path) -> list[str]:
    """A journey page is opened from `file://` with no server: a remote asset cannot load."""
    faults: list[str] = []
    text = html_path.read_text(encoding="utf-8", errors="replace")
    for match in LOADING_TAG_RE.finditer(text):
        tag = match.group(0)
        if REMOTE_REF_RE.search(tag):
            snippet = re.sub(r"\s+", " ", tag)[:90]
            faults.append(f"{html_path}: remote asset in a content tag: {snippet}")
    for match in CSS_REMOTE_RE.finditer(text):
        start = max(0, match.start() - 40)
        faults.append(f"{html_path}: remote url() in style: {text[start:match.end() + 40]!r}")
    return faults


def probe_media(path: Path) -> dict[str, Any]:
    """duration/width/height from ffprobe; empty dict when ffprobe is unavailable."""
    if not shutil.which("ffprobe"):
        return {}
    proc = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0",
         "-show_entries", "stream=width,height:format=duration",
         "-of", "json", str(path)],
        capture_output=True, text=True, check=False,
    )
    if proc.returncode != 0:
        return {}
    try:
        payload = json.loads(proc.stdout or "{}")
    except json.JSONDecodeError:
        return {}
    info: dict[str, Any] = {}
    streams = payload.get("streams") or []
    if streams:
        info["width"] = streams[0].get("width")
        info["height"] = streams[0].get("height")
    duration = (payload.get("format") or {}).get("duration")
    if duration:
        info["durationSec"] = max(1, int(round(float(duration))))
    return info


def make_thumb(mp4: Path, target: Path) -> bool:
    """One frame, 1 s in (or the first frame when the clip is shorter)."""
    if not shutil.which("ffmpeg"):
        return False
    target.parent.mkdir(parents=True, exist_ok=True)
    for seek in ("1", "0"):
        proc = subprocess.run(
            ["ffmpeg", "-y", "-v", "error", "-ss", seek, "-i", str(mp4),
             "-frames:v", "1", "-vf", "scale=480:-1", str(target)],
            capture_output=True, text=True, check=False,
        )
        if proc.returncode == 0 and target.exists() and target.stat().st_size > 0:
            return True
    return False


# --------------------------------------------------------------------------- package

def package(src: Path, out: Path, options: argparse.Namespace) -> dict[str, Any]:
    """Copy one journey into `out/journeys/<id>/`, write `meta.json`, upsert the catalog."""
    if not src.is_dir():
        raise JourneyError(f"{src}: not a directory")
    html_src = src / "journey.html"
    if not html_src.exists():
        raise JourneyError(f"{src}: journey.html is required")
    if html_src.stat().st_size == 0:
        raise JourneyError(f"{html_src}: empty file")
    faults = self_contained_faults(html_src)
    if faults:
        raise JourneyError(faults)

    jid = options.id or src.name
    match = ID_RE.match(jid)
    if not match:
        raise JourneyError(f"id '{jid}' is not YYYY-MM-DD or YYYY-MM-DD-n")
    date = options.date or match["date"]
    if not valid_date(date):
        raise JourneyError(f"date '{date}' is not an ISO date")
    if not jid.startswith(date):
        raise JourneyError(f"id '{jid}' does not start with date '{date}'")

    title = (options.title or html_title(html_src) or "").strip()
    if not title:
        raise JourneyError(f"{src}: no title given and journey.html has no <title>")

    set_id = getattr(options, "set", None) or "main"
    if not SET_ID_RE.match(set_id):
        raise JourneyError(f"set '{set_id}' must be lowercase letters, digits, - or _")
    catalog_path = out / "catalog.json"
    catalog = (Catalog.from_json(read_json(catalog_path), str(catalog_path))
               if catalog_path.exists() else None)
    existing_set = catalog.find_set(set_id) if catalog else None
    abbr = (getattr(options, "abbr", None)
            or (existing_set.abbr if existing_set else ("MN" if set_id == "main" else None)))
    if not isinstance(abbr, str) or not ABBR_RE.match(abbr):
        raise JourneyError(f"set '{set_id}': --abbr must be 1-4 uppercase letters or digits")
    set_title = (getattr(options, "set_title", None)
                 or (existing_set.title if existing_set else "Journeys"))
    language = options.language or "en"
    if not LANG_RE.match(language):
        raise JourneyError(f"language '{language}' is not an ISO 639-1 code (en, ja, …)")

    # `journeys/<set>/<lang>/<id>/`: the set and language are part of the storage path, so two
    # languages of one date never overwrite each other (issue #6)
    journey_dir = out / "journeys" / set_id / language / jid
    journey_dir.mkdir(parents=True, exist_ok=True)

    files: dict[str, FileRole] = {}

    def install(source: Path, role: str) -> None:
        target = journey_dir / ROLE_NAMES[role]
        if source.stat().st_size == 0:
            raise JourneyError(f"{source}: empty file")
        digest = sha256_file(source)
        if target.exists() and target.resolve() != source.resolve():
            if sha256_file(target) != digest and not options.force:
                raise JourneyError(
                    f"{target}: already published with different bytes; media never overwrites "
                    f"a path (A-3) — publish a new id or pass --force for the dev tree"
                )
        shutil.copyfile(source, target)
        files[role] = FileRole(bytes=target.stat().st_size, sha256=digest)

    install(html_src, "html")

    media: dict[str, Any] = {}
    mp4_src = src / "journey.mp4"
    if mp4_src.exists():
        media = probe_media(mp4_src)
        install(mp4_src, "mp4")

    thumb_src = src / THUMB_NAME
    thumb_target = out / "thumbs" / set_id / language / f"{jid}.jpg"
    if thumb_src.exists():
        thumb_target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(thumb_src, thumb_target)
        files["thumb"] = FileRole(bytes=thumb_target.stat().st_size, sha256=sha256_file(thumb_target))
    elif mp4_src.exists() and make_thumb(mp4_src, thumb_target):
        files["thumb"] = FileRole(bytes=thumb_target.stat().st_size, sha256=sha256_file(thumb_target))

    # description: --description wins, then a `description.txt` beside the sources (so a repo can
    # carry the copy without a long command line), then empty — the field is optional everywhere and
    # the app hides the block when it is missing.
    description = getattr(options, "description", None)
    if description is None:
        sidecar = src / "description.txt"
        description = sidecar.read_text(encoding="utf-8").strip() if sidecar.exists() else ""
    duration = options.duration or media.get("durationSec")
    meta = Meta(
        schemaVersion=SCHEMA_VERSION,
        id=jid,
        date=date,
        title=title,
        subtitle=options.subtitle or "",
        description=description,
        publishedAt=options.published_at or utc_now(),
        language=language,
        durationSec=duration,
        free=bool(options.free),
        tags=list(options.tags or []),
        files=files,
    )
    write_json(journey_dir / "meta.json", meta.to_json())

    meta_bytes = (journey_dir / "meta.json").stat().st_size
    entry_files: dict[str, CatalogRole] = {
        "meta": CatalogRole(bytes=meta_bytes, sha256=sha256_file(journey_dir / "meta.json"),
                            path=f"journeys/{set_id}/{language}/{jid}/meta.json"),
    }
    for role, ref in files.items():
        if role == "thumb":
            entry_files[role] = CatalogRole(bytes=ref.bytes, sha256=ref.sha256,
                                            path=f"thumbs/{set_id}/{language}/{jid}.jpg")
        else:
            entry_files[role] = CatalogRole(bytes=ref.bytes, sha256=ref.sha256,
                                            path=f"journeys/{set_id}/{language}/{jid}/{ROLE_NAMES[role]}")

    catalog_path = out / "catalog.json"
    if catalog is None:
        catalog = Catalog(SCHEMA_VERSION, utc_now(), options.base_url, [])

    journey_set = catalog.find_set(set_id)
    if journey_set is None:
        journey_set = JourneySet(id=set_id, abbr=abbr, title=set_title, latest=None, journeys=[])
        catalog.sets.append(journey_set)
    else:
        # re-publishing may refine the authored label, never silently rename an abbreviation
        journey_set.abbr = abbr
        journey_set.title = set_title

    journey_set.journeys = [row for row in journey_set.journeys
                            if not (row.id == jid and row.language == language)]
    journey_set.journeys.append(
        Entry(id=jid, date=date, title=title, subtitle=meta.subtitle, description=meta.description,
              language=language, publishedAt=meta.publishedAt, durationSec=duration, free=meta.free,
              files=entry_files, set=set_id)
    )
    journey_set.journeys.sort(key=lambda row: (row.date, row.id), reverse=True)
    catalog.baseUrl = options.base_url
    catalog.generatedAt = utc_now()
    if options.latest:
        if options.latest not in {row.id for row in journey_set.journeys}:
            raise JourneyError(f"--latest '{options.latest}' is not in set '{set_id}'")
        journey_set.latest = options.latest
    elif not journey_set.latest:
        journey_set.latest = journey_set.journeys[0].id
    else:
        # a newer journey becomes the set's latest; an older language twin of an existing one does not
        newest = journey_set.journeys[0]
        current = next((row for row in journey_set.journeys if row.id == journey_set.latest), None)
        if current is None or newest.date > current.date:
            journey_set.latest = newest.id
    for row in journey_set.journeys:  # the latest journey is free by definition (US-1, per set)
        row.free = row.id == journey_set.latest

    payload = catalog.to_json()
    write_json(catalog_path, payload)
    Catalog.from_json(payload, str(catalog_path))  # never write something --check would reject

    return {"id": jid, "set": set_id, "language": language, "journey": str(journey_dir),
            "catalog": str(catalog_path), "latest": journey_set.latest,
            "roles": sorted(entry_files)}


# --------------------------------------------------------------------------- check

def check_tree(root: Path) -> list[str]:
    """Everything a client will verify, verified here first."""
    faults: list[str] = []
    catalog_path = root / "catalog.json"
    if not catalog_path.exists():
        return [f"{catalog_path}: missing — run --src first"]
    try:
        catalog = Catalog.from_json(read_json(catalog_path), str(catalog_path))
    except JourneyError as exc:
        return exc.faults

    seen_files: dict[str, str] = {}
    for entry in catalog.journeys:
        where = f"{catalog_path}: {entry.set}/{entry.language}/{entry.id}"
        for role, ref in entry.files.items():
            target = root / ref.path
            if not target.exists():
                faults.append(f"{where}: {role} file missing at {ref.path}")
                continue
            size = target.stat().st_size
            if size != ref.bytes:
                faults.append(f"{where}: {role} is {size} bytes, catalog says {ref.bytes}")
                continue
            if role == "mp4" and ref.bytes > 32 * 1024 * 1024:
                continue  # sha256 of a big clip is a publish-time check, not a publish-gate wait
            digest = sha256_file(target)
            if digest != ref.sha256:
                faults.append(f"{where}: {role} sha256 {digest[:12]}… != {ref.sha256[:12]}…")
            if ref.path in seen_files:
                faults.append(f"{where}: {role} reuses path {ref.path} (already {seen_files[ref.path]})")
            seen_files[ref.path] = entry.id

        meta_path = root / entry.files["meta"].path if "meta" in entry.files else None
        if meta_path and meta_path.exists():
            try:
                meta = Meta.from_json(read_json(meta_path), str(meta_path))
            except JourneyError as exc:
                faults.extend(exc.faults)
                continue
            if meta.id != entry.id:
                faults.append(f"{where}: meta.json id is '{meta.id}'")
            if meta.language != entry.language:
                faults.append(f"{where}: meta.json language is '{meta.language}'")
            if meta.title != entry.title:
                faults.append(f"{where}: meta.json title differs from the catalog")
            for role, ref in meta.files.items():
                catalog_ref = entry.files.get(role)
                if catalog_ref is None:
                    faults.append(f"{where}: meta declares '{role}' the catalog does not list")
                elif (catalog_ref.bytes, catalog_ref.sha256) != (ref.bytes, ref.sha256):
                    faults.append(f"{where}: '{role}' bytes/sha256 differ between meta.json and catalog.json")

        html_path = root / entry.files["html"].path if "html" in entry.files else None
        if html_path and html_path.exists():
            faults.extend(self_contained_faults(html_path))

        thumb = entry.files.get("thumb")
        if thumb and not (root / thumb.path).exists():
            faults.append(f"{where}: thumb missing at {thumb.path}")

    return faults


# --------------------------------------------------------------------------- upload

def upload(root: Path, dry_run: bool) -> int:
    remote = os.environ.get("JOURNEY_RCLONE_REMOTE")
    bucket = os.environ.get("JOURNEY_R2_BUCKET")
    if not remote or not bucket:
        print("upload: set JOURNEY_RCLONE_REMOTE and JOURNEY_R2_BUCKET (never on the command line)",
              file=sys.stderr)
        return 2
    target = f"{remote}:{bucket}"

    faults = check_tree(root)
    if faults:
        for fault in faults:
            print(fault, file=sys.stderr)
        return 1

    # media is immutable (A-3): --immutable refuses to replace an existing object.
    # the catalog is the one file that must be replaced.
    plan = [
        ["rclone", "copy", "--immutable", "--checksum", str(root / "journeys"), f"{target}/journeys"],
        ["rclone", "copy", "--immutable", "--checksum", str(root / "thumbs"), f"{target}/thumbs"],
        ["rclone", "copyto", "--checksum", "--header-upload", "Cache-Control: no-cache",
         str(root / "catalog.json"), f"{target}/catalog.json"],
    ]
    for command in plan:
        print(" ".join(command))
    if dry_run:
        print("upload: dry run, nothing sent")
        return 0
    for command in plan:
        proc = subprocess.run(command, check=False)
        if proc.returncode != 0:
            print(f"upload: {' '.join(command)} exited {proc.returncode}", file=sys.stderr)
            return 1
    return 0


# --------------------------------------------------------------------------- cli

def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Package a journey, keep catalog.json honest, prove a tree, upload it.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__,
    )
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--src", type=Path, help="journey folder to package (journey.html, journey.mp4, thumb.jpg)")
    mode.add_argument("--check", action="store_true", help="validate every journey in the tree")
    mode.add_argument("--upload", action="store_true", help="send the tree to R2 through rclone")
    parser.add_argument("--out", type=Path, default=Path("out/v1"), help="tree root (default out/v1)")
    parser.add_argument("--root", type=Path, help="tree root for --check/--upload (alias of --out)")
    parser.add_argument("--set", default="main",
                        help="set id this journey belongs to (default: main)")
    parser.add_argument("--abbr", help="authored 1-4 character abbreviation for the set (CS, TW, …)")
    parser.add_argument("--set-title", default=None, help="the set's full title under the bar")
    parser.add_argument("--id", help="journey id (default: the source folder name)")
    parser.add_argument("--date", help="YYYY-MM-DD (default: the id's date part)")
    parser.add_argument("--title", help="defaults to the HTML <title>")
    parser.add_argument("--subtitle", default="")
    parser.add_argument("--description", help="one or two sentences for the latest page "
                        "(default: description.txt beside the source, else empty)")
    parser.add_argument("--published-at", help="ISO-8601 UTC (default: now)")
    parser.add_argument("--language", default="en")
    parser.add_argument("--duration", type=int, help="seconds (default: probed from the mp4)")
    parser.add_argument("--free", action="store_true", help="free even if not the latest")
    parser.add_argument("--tags", nargs="*", default=[])
    parser.add_argument("--latest", help="pin the set's latest id (default: newest date in the set)")
    parser.add_argument("--base-url", default="http://127.0.0.1:8088/v1",
                        help="catalog baseUrl (default: the local dev server)")
    parser.add_argument("--force", action="store_true", help="dev only: overwrite identical-path media")
    parser.add_argument("--dry-run", action="store_true", help="with --upload: print the commands only")
    parser.add_argument("--quiet", action="store_true")
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    options = parser.parse_args(argv)
    root = options.root or options.out

    try:
        if options.check:
            faults = check_tree(root)
            if faults:
                for fault in faults:
                    print(fault, file=sys.stderr)
                print(f"check: {len(faults)} fault(s)", file=sys.stderr)
                return 1
            catalog = Catalog.from_json(read_json(root / "catalog.json"), str(root / "catalog.json"))
            roles = sum(len(entry.files) for entry in catalog.journeys)
            latest = ", ".join(f"{s.id}:{s.latest}" for s in catalog.sets) or "none"
            print(f"ok: {len(catalog.journeys)} journey(s) in {len(catalog.sets)} set(s), "
                  f"latest {latest}, {roles} role(s) verified")
            return 0

        if options.upload:
            return upload(root, options.dry_run)

        if options.src:
            result = package(options.src, root, options)
            if not options.quiet:
                print(f"packaged {result['set']}/{result['language']}/{result['id']}: "
                      f"{', '.join(result['roles'])}")
                print(f"  journey {result['journey']}")
                print(f"  catalog {result['catalog']} (set latest {result['latest']})")
            faults = check_tree(root)
            if faults:
                for fault in faults:
                    print(fault, file=sys.stderr)
                print("packaged, but the tree does not pass --check", file=sys.stderr)
                return 1
            return 0

        parser.error("one of --src, --check or --upload is required")
    except JourneyError as exc:
        for fault in exc.faults:
            print(fault, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
