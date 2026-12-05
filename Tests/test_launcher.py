import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile


LAUNCHER = Path(__file__).resolve().parents[1] / "Install-IceMiceTV.command"


@unittest.skipUnless(sys.platform == "darwin", "exercises the macOS installer")
class LauncherChecks(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        work = tempfile.TemporaryDirectory()
        cls.addClassCleanup(work.cleanup)
        cls.probe = Path(work.name) / "version-probe"
        # No fixture executable has the ability to quit a running IceMiceTV instance.
        code = """
            #import <Foundation/Foundation.h>
            #include <string.h>
            int main(int argc, char **argv) {
                if (argc != 2 || strcmp(argv[1], "--version") != 0) return 17;
                @autoreleasepool {
                    NSString *v = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
                    if (!v) return 18;
                    printf("IceMiceTV %s\\n", v.UTF8String);
                }
                return 0;
            }
        """
        subprocess.run(["/usr/bin/xcrun", "clang", "-x", "objective-c", "-", "-framework", "Foundation",
                        "-o", str(cls.probe)], input=code, text=True, check=True, capture_output=True)

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.folder = Path(self.temp.name)
        self.launcher = self.folder / LAUNCHER.name
        shutil.copy(LAUNCHER, self.launcher)
        self.trace = self.folder / "update-called"

    def launch(self, *args):
        return subprocess.run(
            ["/bin/bash", str(self.launcher), *args], text=True, capture_output=True,
            env=dict(os.environ, ICEMICE_INSTALL_TRACE=str(self.trace)), timeout=30,
        )

    def add_release(self, version, archived, bundle_id=None):
        parent = self.folder / ("fixtures/" + version if archived else ".")
        app = parent / "IceMiceTV.app"
        contents = app / "Contents"
        (contents / "MacOS").mkdir(parents=True)
        (contents / "Resources").mkdir()
        shutil.copy(self.probe, contents / "MacOS/IceMiceTV")
        info = plistlib.loads((LAUNCHER.parent / "Info.plist").read_bytes())
        info["CFBundleShortVersionString"] = version
        info["CFBundleIdentifier"] = bundle_id or "org.icemicetv.viewer.build-" + "0" * 24
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        # These fixtures can only record which updater ran. They never stop or install an app.
        (contents / "Resources/update.py").write_text(
            "import os, pathlib\n"
            f"pathlib.Path(os.environ['ICEMICE_INSTALL_TRACE']).write_text({version!r})\n"
        )
        subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", str(app)],
                       check=True, capture_output=True)
        if archived:
            with zipfile.ZipFile(self.folder / f"IceMiceTV-{version}-macOS.zip", "w") as archive:
                for path in app.rglob("*"):
                    if path.is_file():
                        archive.write(path, Path("IceMiceTV/IceMiceTV.app") / path.relative_to(app))
        return app

    def test_missing_release(self):
        for args in [(), ("--version",)]:
            with self.subTest(args=args):
                self.assertNotEqual(self.launch(*args).returncode, 0)
                self.assertFalse(self.trace.exists())

    def test_numeric_selection_adjacent_bundle_and_version_probe(self):
        self.add_release("1.10.0", archived=True)
        self.add_release("1.9.0", archived=True)
        self.add_release("1.9.12", archived=True)
        (self.folder / "IceMiceTV-9.0-preview-macOS.zip").write_bytes(b"unrelated")
        for expected in ["1.10.0", "1.8.0"]:
            with self.subTest(expected=expected):
                if expected == "1.8.0":
                    self.add_release(expected, archived=False)
                result = self.launch("--version")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(expected, result.stdout)
                self.assertFalse(self.trace.exists())
                result = self.launch()
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.trace.read_text(), expected)
                self.trace.unlink()

    def test_version_checks_bundle_signature(self):
        app = self.add_release("1.0.0", archived=False)
        (app / "Contents/Resources/update.py").write_text("# changed since signing\n")
        self.assertNotEqual(self.launch("--version").returncode, 0)
        self.assertFalse(self.trace.exists())

    def test_unrelated_signed_app_is_rejected(self):
        self.add_release("1.0.0", archived=False, bundle_id="org.example.another-app")
        for args in [(), ("--version",)]:
            with self.subTest(args=args):
                self.assertNotEqual(self.launch(*args).returncode, 0)
                self.assertFalse(self.trace.exists())
