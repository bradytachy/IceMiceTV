import io
import json
import os
import tempfile
import unittest
from email.message import Message
from pathlib import Path
from unittest.mock import patch

from catalog import API, ROOT, build, public_venues


def read_catalog(directory):
    js = (directory / "data/catalog.js").read_text()
    return json.loads(js[len("const catalog = "):-2])


class CatalogTests(unittest.TestCase):
    def setUp(self):
        self.fixture = {
            "id": 101, "name": "Example Sports Centre", "city": "Example City",
            "province": {"name": "Example Region", "country": {"name": "Example Country"}},
            "venueStatus": {"name": "Active"},
            "surfaces": [{"id": 201, "venueId": 101, "name": "Court A",
                          "surfaceStatus": {"name": "Active"}, "sports": [{"name": "Basketball"}],
                          "feedModes": [{"name": "Live"}, {"name": "VOD"}]}],
        }

    def test_global_catalog_and_native_picker_cover_the_same_surfaces(self):
        directory = read_catalog(ROOT)
        venues = directory["venues"]
        options = json.loads((ROOT / "surfaces.json").read_bytes())
        surfaces = {s["id"]: (v["id"], s["name"]) for v in venues for s in v["surfaces"]}
        self.assertEqual((ROOT / "web/catalog.js").read_bytes(), (ROOT / "data/catalog.js").read_bytes())
        self.assertEqual(directory["source"], API)
        self.assertGreater(len(venues), 2000)
        self.assertGreater(len(surfaces), 4000)
        self.assertEqual(len({v["id"] for v in venues}), len(venues))
        self.assertEqual(len(surfaces), sum(len(v["surfaces"]) for v in venues))
        self.assertEqual(len(options), len(surfaces))
        self.assertEqual({o["id"] for o in options}, surfaces.keys())
        self.assertTrue({"Canada", "Sweden", "USA"} <= {v["country"] for v in venues})
        samples = {860: (524, "Main Rink"), 3776: (1941, "Rink #1"), 1951: (1267, "Rink #1")}
        for surface_id, expected in samples.items():
            self.assertEqual(surfaces[surface_id], expected)

    def test_missing_coordinates_inactive_surfaces_and_empty_venues(self):
        v = self.fixture
        other = dict(v, id=8000, name="International venue", latitude=None, longitude=None,
                     province={"name": None, "country": {"name": "Sweden"}},
                     surfaces=[dict(v["surfaces"][0], id=9000, venueId=8000,
                                    surfaceStatus={"name": "Closed"})])
        empty = dict(v, id=8001, name="Pending venue", surfaces=[])
        with tempfile.TemporaryDirectory() as td:
            destination = Path(td)
            build([v, other, empty], destination, "fixture")
            venues = {row["id"]: row for row in read_catalog(destination)["venues"]}
            self.assertEqual(set(venues), {101, 8000, 8001})
            self.assertEqual(venues[8000]["country"], "Sweden")
            self.assertEqual(venues[8000]["surfaces"][0]["status"], "Closed")
            self.assertEqual(venues[8001]["surfaces"], [])
            self.assertNotIn("miles", venues[101])
            self.assertNotIn("requested", venues[101])
            self.assertIn("VOD", venues[101]["surfaces"][0]["modes"])

    def test_invalid_snapshots_leave_all_published_files_intact(self):
        v = self.fixture
        bad_parent = dict(v, surfaces=[dict(v["surfaces"][0], venueId=123)])
        duplicate_surface = dict(v, surfaces=v["surfaces"] * 2)
        with tempfile.TemporaryDirectory() as td:
            destination = Path(td)
            build([v], destination, "original")
            files = [p for p in destination.rglob("*") if p.is_file()]
            original = [p.read_bytes() for p in files]
            for bad in ([], [v, v], [bad_parent], [duplicate_surface]):
                with self.assertRaises(ValueError):
                    build(bad, destination, "bad")
                self.assertEqual([p.read_bytes() for p in files], original)

    def test_failed_install_rolls_back_other_catalog_files(self):
        with tempfile.TemporaryDirectory() as td:
            dest = Path(td)
            build([self.fixture], dest, "original")
            files = [p for p in dest.rglob("*") if p.is_file()]
            before = [p.read_bytes() for p in files]
            replace = os.replace

            def fail_on_native(source, target):
                if source.name == "surfaces.json":
                    raise OSError("injected write failure")
                replace(source, target)

            with patch("catalog.os.replace", side_effect=fail_on_native), self.assertRaises(OSError):
                build([self.fixture], dest, "new")
            self.assertEqual([p.read_bytes() for p in files], before)

    def test_next_page(self):
        first, second = io.BytesIO(b'[{"id":1}]'), io.BytesIO(b'[{"id":2}]')
        for stream in (first, second):
            stream.headers, stream.status = Message(), 200
        first.headers["Link"] = '<?page=2>; rel="next"'
        with patch("catalog.urlopen", side_effect=[first, second]) as fetch:
            self.assertEqual(public_venues(), [{"id": 1}, {"id": 2}])
        self.assertEqual(fetch.call_args_list[1].args[0], API + "?page=2")
