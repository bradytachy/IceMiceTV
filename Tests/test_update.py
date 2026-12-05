import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

RES = Path(__file__).resolve().parents[1] / "Resources"
sys.path.insert(0, str(RES))
from dashboard import Dashboard
from update import clear_legacy_sign_in, install, open_app

FIXTURE_PUBLISHER = "org.fixture"
FIXTURE_DIGEST = hashlib.sha256(FIXTURE_PUBLISHER.encode()).hexdigest()


class Request:
    def __init__(self, request):
        self.data = io.BytesIO(request)
        self.output = bytearray()

    def makefile(self, *args):
        return self.data

    def sendall(self, data):
        self.output.extend(data)


class QuietHandler(Dashboard):
    def log_message(self, *args):
        pass


def dispatch(method, path, headers=()):
    request = Request(("\r\n".join([f"{method} {path} HTTP/1.0", "Host: 127.0.0.1:8741", *headers, "", ""])).encode())
    server = SimpleNamespace(mac_viewer=True, surface_ids={s["id"] for s in json.loads((RES/"surfaces.json").read_text())})
    printed = io.StringIO()
    with contextlib.redirect_stdout(printed):
        QuietHandler(request, ("127.0.0.1", 1), server)
    return bytes(request.output), printed.getvalue()


class UpdateChecks(unittest.TestCase):
    def test_installer_opens_guide_without_tuning(self):
        app = Path("/example/IceMiceTV.app")
        with patch("update.subprocess.run") as run:
            open_app(app)
        run.assert_called_once_with(["/usr/bin/open", str(app)], check=True)

    def test_dashboard(self):
        data, _ = dispatch("GET", "/")
        self.assertIn(b"IceMiceTV <span>by BR4DY</span>", data)
        self.assertIn(b'src="mascot.png"', data)
        self.assertNotIn(b"Rink guide", data)
        self.assertNotIn(b"<h1>IceMice</h1>", data)
        for path in ("/account.json", "/personal/account.json", "/settings.py"):
            self.assertIn(b"404", dispatch("GET", path)[0].splitlines()[0])
        headers = ["Origin: http://127.0.0.1:8741", "X-IceMiceTV: tune"]
        for pane, sid in ((1,2517), (2,1614), (1,860), (2,860)):
            response, command = dispatch("POST", f"/screen/{pane}/{sid}", headers)
            self.assertIn(b"204", response.splitlines()[0])
            self.assertEqual(command, f"TUNE {pane} {sid}\n")
        self.assertIn(b"403", dispatch("POST","/screen/1/2517")[0].splitlines()[0])
        self.assertIn(b"404", dispatch("POST","/screen/1/99999",headers)[0].splitlines()[0])

    def make_legacy(self, home):
        app = home / "Applications/IceMiceTV.app"
        personal = app / "Contents/Resources/personal"
        personal.mkdir(parents=True)
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": FIXTURE_PUBLISHER + ".rinkguide"}))
        (personal / "account.json").write_text("fixture")
        return app

    @patch("update.LEGACY_PUBLISHER_DIGEST", FIXTURE_DIGEST)
    def test_cleanup_only_removes_viewer_accounts_and_pre_release_profiles(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            library = home / "Library"
            own = FIXTURE_PUBLISHER + ".icemicetv.build-" + "a" * 24
            unrelated = library / "WebKit/org.other.rinkguide"
            separate = library / "WebKit/com.apple.Safari"
            public = library / ("WebKit/org.icemicetv.viewer.build-" + "b" * 24)
            for folder in (unrelated, separate, public):
                folder.mkdir(parents=True)
                (folder / "keep").touch()
            remove = [library / "Application Support" / name / "account.json" for name in ("IceMice", "IceMiceTV")]
            remove.extend([library / "Application Support/IceMiceTV/feed-check.json",
                           library / "HTTPStorages" / (own + ".binarycookies"),
                           library / "Caches" / own / "Cache.db",
                           library / "WebKit" / own / "WebsiteData/cookie"])
            for item in remove:
                item.parent.mkdir(parents=True, exist_ok=True)
                item.write_text("dummy")
            (library / "WebKit" / (FIXTURE_PUBLISHER + ".rinkguide")).symlink_to(separate, target_is_directory=True)
            clear_legacy_sign_in(home)
            clear_legacy_sign_in(home)
            self.assertFalse(any(item.exists() for item in remove))
            self.assertTrue(all((folder / "keep").exists() for folder in (unrelated, separate, public)))
            link_parent = library / "Application Support/IceMice"
            link_parent.rmdir()
            (separate / "account.json").touch()
            link_parent.symlink_to(separate, target_is_directory=True)
            clear_legacy_sign_in(home)
            self.assertTrue((separate / "account.json").is_file())

    @unittest.skipUnless(os.environ.get("ICEMICE_TEST_BUNDLE"), "requires built bundle")
    @patch("update.LEGACY_PUBLISHER_DIGEST", FIXTURE_DIGEST)
    def test_install_reinstall_trash_and_rollback(self):
        source = Path(os.environ["ICEMICE_TEST_BUNDLE"])
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            old = self.make_legacy(home)
            account = home / "Library/Application Support/IceMiceTV/account.json"
            account.parent.mkdir(parents=True)
            account.write_text("dummy")
            seen = []
            trashdir = home/"Trash"
            trashdir.mkdir()
            def trash(item):
                item.rename(trashdir/item.name)
            def fail(app):
                raise RuntimeError("simulated launch failure")
            with self.assertRaises(RuntimeError):
                install(source, home, stop=lambda app: None, launch=fail, trash=trash)
            self.assertTrue((old/"Contents/Resources/personal/account.json").exists())
            self.assertTrue(account.is_file())
            self.assertEqual(list(trashdir.iterdir()),[])
            dest = install(source, home, stop=lambda app:None, launch=seen.append, trash=trash)
            self.assertEqual(seen,[dest])
            self.assertEqual(dest.name,"IceMiceTV.app")
            self.assertTrue((dest/"Contents/MacOS/IceMiceTV").is_file())
            self.assertFalse((dest/"Contents/Resources/personal/account.json").exists())
            self.assertFalse(account.exists())
            self.assertFalse(list(trashdir.rglob("account.json")))
            self.assertEqual(len(list(trashdir.rglob("IceMiceTV.app"))),1)
            self.assertEqual(install(source, home, stop=lambda app:None, launch=seen.append, trash=trash), dest)
            self.assertEqual(len(list(trashdir.rglob("IceMiceTV.app"))),1)
