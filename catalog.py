"""Refresh the offline worldwide directory from LiveBarn's public venue listings."""
import argparse
import fcntl
import json
import os
import re
from datetime import datetime, timezone
from pathlib import Path
import tempfile
from urllib.parse import urljoin, urlsplit
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parent / "Resources"
API = "https://watchapi.livebarn.com/api/v2.0.0/staticdata/venues"


def public_venues():
    """The static feed returns an array. Follow same-endpoint next links if supplied."""
    url = API
    seen = set()
    venues = []
    while url:
        if url in seen or urlsplit(url)[:3] != urlsplit(API)[:3]:
            raise ValueError("Unexpected pagination link in the venue directory")
        seen.add(url)
        with urlopen(url, timeout=60) as response:
            rows = json.load(response)
            if not isinstance(rows, list):
                raise ValueError("Expected a venue array")
            venues.extend(rows)
            links = ",".join(response.headers.get_all("Link", []))
            next_page = re.search(r'<([^>]+)>\s*;\s*rel="?next"?(?:\s*[,;]|$)', links, re.I)
            url = urljoin(url, next_page[1]) if next_page else None
            if response.status == 206 and not url:
                raise ValueError("Received only part of the venue directory")
    return venues


def identifier(value, seen, subject):
    if type(value) is not int or value <= 0 or value in seen:
        raise ValueError(f"Missing, invalid, or duplicate {subject} ID")
    seen.add(value)
    return value


def names(items):
    return ", ".join(item["name"] for item in items)


def catalog_rows(source):
    if not isinstance(source, list) or not source:
        raise ValueError("Expected a nonempty LiveBarn venue array")
    venue_ids, surface_ids = set(), set()
    venues = []
    for record in source:
        venue_id = identifier(record["id"], venue_ids, "venue")
        province = record.get("province") or {}
        surfaces = []
        for item in record["surfaces"]:
            if item["venueId"] != venue_id:
                raise ValueError("Mismatched surface parent")
            surfaces.append({
                "id": identifier(item["id"], surface_ids, "surface"),
                "name": item["name"], "status": (item.get("surfaceStatus") or {}).get("name"),
                "sports": names(item.get("sports") or []), "modes": names(item.get("feedModes") or []),
            })
        surfaces.sort(key=lambda s: (s["name"].casefold(), s["id"]))
        venues.append({
            "id": venue_id, "name": record["name"], "city": record.get("city"),
            "state": province.get("name"), "country": (province.get("country") or {}).get("name"),
            "address": record.get("address1"), "status": (record.get("venueStatus") or {}).get("name"),
            "surfaces": surfaces,
        })
    if not surface_ids:
        raise ValueError("The venue directory has no surfaces")
    venues.sort(key=lambda v: (v["name"].casefold(), v["id"]))
    return venues


def encode(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"), allow_nan=False)


def build(source, directory, as_of):
    venues = catalog_rows(source)
    def array(rows):
        return "[\n" + ",\n".join(encode(row) for row in rows) + "\n]"

    dashboard = ('const catalog = {"date":' + encode(as_of) + ',"source":' + encode(API)
                 + ',"venues":' + array(venues) + '};\n')
    options = []
    for venue in venues:
        location = ", ".join(filter(None, (venue["city"], venue["state"], venue["country"])))
        for surface in venue["surfaces"]:
            options.append({"id": surface["id"], "label": f'{venue["name"]} · {surface["name"]}',
                            "location": location})
    outputs = {"data/catalog.js": dashboard, "web/catalog.js": dashboard,
               "surfaces.json": array(options) + "\n"}
    directory.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=directory) as staging:
        staged = Path(staging)
        for name, contents in outputs.items():
            (staged / name).parent.mkdir(parents=True, exist_ok=True)
            (directory / name).parent.mkdir(parents=True, exist_ok=True)
            (staged / name).write_text(contents, encoding="utf-8")
        # Two refreshes can finish fetching at the same time. Serialize installation
        # and keep the prior files available until every replacement succeeds.
        lock = os.open(directory, os.O_RDONLY)
        installed = []
        try:
            fcntl.flock(lock, fcntl.LOCK_EX)
            for name in outputs:
                target = directory / name
                if target.exists():
                    os.link(target, (staged / name).with_suffix(".previous"))
            try:
                for name in outputs:
                    os.replace(staged / name, directory / name)
                    installed.append(name)
            except OSError:
                for name in reversed(installed):
                    previous = (staged / name).with_suffix(".previous")
                    if previous.exists():
                        os.replace(previous, directory / name)
                    else:
                        (directory / name).unlink()
                raise
        finally:
            os.close(lock)
    return venues


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, help="Import a saved public venue array")
    parser.add_argument("--as-of", help="UTC ISO timestamp of a saved snapshot")
    args = parser.parse_args()
    if args.as_of and not args.input:
        parser.error("--as-of requires --input")
    records = json.loads(args.input.read_bytes()) if args.input else public_venues()
    stamp = args.as_of or datetime.now(timezone.utc).isoformat(timespec="seconds")
    rows = build(records, ROOT, stamp)
    print(f'{len(rows):,} venues, {sum(len(v["surfaces"]) for v in rows):,} surfaces')
