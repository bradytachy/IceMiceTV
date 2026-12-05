"""Install the signed IceMiceTV build into the user's Applications folder."""
import fcntl
import hashlib
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

PUBLIC_VIEWER = re.compile(r"org\.icemicetv\.viewer\.build-[0-9a-f]{24}")
LEGACY_VIEWER = re.compile(r"([^.]+\.[^.]+)\.(?:rinkguide|(?:icemice|icemicetv)\.build-[0-9a-f]{24})")
# Recognize only the original pre-release publisher for cleanup.
LEGACY_PUBLISHER_DIGEST = "43335d82fdf628ed20b58c0c4ef203ce72fa7e3e9873727328947440280a9919"
APP_NAMES = ("IceMiceTV.app", "IceMice.app", "Rink Guide.app", "RinkGuide.app")


def identity(app):
    try:
        with (app / "Contents/Info.plist").open("rb") as f:
            info = plistlib.load(f)
        value = info.get("CFBundleIdentifier") if isinstance(info, dict) else None
        return value if isinstance(value, str) else ""
    except (FileNotFoundError, NotADirectoryError, ValueError, plistlib.InvalidFileException):
        return ""


def is_viewer(bundle_id):
    return bool(PUBLIC_VIEWER.fullmatch(bundle_id)) or is_legacy_viewer(bundle_id)


def is_legacy_viewer(bundle_id):
    match = LEGACY_VIEWER.fullmatch(bundle_id)
    return bool(match and hashlib.sha256(match[1].encode()).hexdigest() == LEGACY_PUBLISHER_DIGEST)


def verify(app):
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(app)], check=True)


def remove_finder_metadata(staged):
    # Finder decorates app bundles in some folders. Retain Gatekeeper quarantine.
    for attr in ("com.apple.FinderInfo", "com.apple.ResourceFork"):
        subprocess.run(["/usr/bin/xattr", "-dr", attr, str(staged)], check=True)


def stop_previous(staged):
    subprocess.run([str(staged / "Contents/MacOS/IceMiceTV"), "--quit-previous-viewer"], check=True)


def open_app(app):
    subprocess.run(["/usr/bin/open", str(app)], check=True)


def has_linked_parent(path, root):
    parent = path.parent
    while parent != root:
        if parent.is_symlink() or parent == parent.parent:
            return True
        parent = parent.parent
    return False


def remove_legacy_file(path, root):
    if not has_linked_parent(path, root):
        path.unlink(missing_ok=True)


def clear_legacy_sign_in(home):
    # The previous viewer saved account details and used a persistent WebKit profile.
    # Only erase its own known paths. Login data is never read.
    library = home / "Library"
    for name in ("IceMiceTV", "IceMice"):
        remove_legacy_file(library / "Application Support" / name / "account.json", home)
    remove_legacy_file(library / "Application Support/IceMiceTV/feed-check.json", home)
    for parent in ("WebKit", "HTTPStorages", "Caches"):
        folder = library / parent
        if has_linked_parent(folder, home) or folder.is_symlink() or not folder.is_dir():
            continue
        for item in folder.iterdir():
            name = item.stem if parent == "HTTPStorages" and item.suffix == ".binarycookies" else item.name
            if is_legacy_viewer(name):
                if item.is_symlink() or not item.is_dir():
                    item.unlink(missing_ok=True)
                else:
                    shutil.rmtree(item)


def clean_previous_bundle_accounts(backup, home):
    if has_linked_parent(backup, home) or backup.is_symlink() or not backup.is_dir():
        raise ValueError("Unrecognized backup location.")
    for name in APP_NAMES:
        app = backup / name
        if not app.is_symlink() and is_legacy_viewer(identity(app)):
            remove_legacy_file(app / "Contents/Resources/personal/account.json", home)


def install(source, home, stop=stop_previous, launch=open_app, trash=None):
    if trash is None:
        def trash(path):
            subprocess.run([str(source / "Contents/MacOS/IceMiceTV"), "--trash-old-version", str(path)], check=True)

    source_id = identity(source)
    if not PUBLIC_VIEWER.fullmatch(source_id):
        raise ValueError("The selected bundle is not an IceMiceTV release.")
    apps = home / "Applications"
    support = home / "Library/Application Support/IceMiceTV"
    dest = apps / "IceMiceTV.app"
    if any(path.is_symlink() or has_linked_parent(path, home) for path in (dest, support, support / "update.lock", support / "Pending cleanup")):
        raise ValueError("The install or backup location contains a symbolic link.")
    apps.mkdir(parents=True, exist_ok=True)
    support.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (support / "update.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if dest.exists() and not is_viewer(identity(dest)):
            raise ValueError("Another app occupies the IceMiceTV installation path.")
        with tempfile.TemporaryDirectory(prefix=".IceMiceTV-update-", dir=apps) as work:
            staged = Path(work) / "IceMiceTV.app"
            subprocess.run(["/usr/bin/ditto", str(source), str(staged)], check=True)
            remove_finder_metadata(staged)
            verify(staged)
            healthy = False
            if identity(dest) == source_id:
                try:
                    verify(dest)
                    healthy = True
                except subprocess.CalledProcessError:
                    pass
            stop(staged)
            legacy = [apps / name for name in APP_NAMES[1:]]
            prior = [p for p in legacy if not p.is_symlink() and p.is_dir() and is_viewer(identity(p))]
            if dest.exists() and not healthy:
                prior.append(dest)
            moved = []
            backup = None
            installed = False
            try:
                if prior:
                    backups = support / "Pending cleanup"
                    backups.mkdir(mode=0o700, exist_ok=True)
                    backup = Path(tempfile.mkdtemp(prefix="Previous IceMiceTV - ", dir=backups))
                    for old in prior:
                        archived = backup / old.name
                        old.rename(archived)
                        moved.append((old, archived))
                if not healthy:
                    staged.rename(dest)
                    installed = True
                    remove_finder_metadata(dest)
                    verify(dest)
                launch(dest)
            except BaseException:
                if installed:
                    dest.rename(Path(work) / "failed.app")
                for old, archived in reversed(moved):
                    archived.rename(old)
                if backup is not None:
                    backup.rmdir()
                raise
            clear_legacy_sign_in(home)
            previous = support / "Pending cleanup"
            pending = sorted(previous.glob("Previous IceMiceTV - *")) if previous.is_dir() else []
            for item in pending:
                clean_previous_bundle_accounts(item, home)
                try:
                    trash(item)
                except (OSError, subprocess.CalledProcessError) as error:
                    print(f"Installed. Could not move {item} to Trash: {error}", file=sys.stderr)
    return dest


if __name__ == "__main__":
    os.umask(0o077)
    try:
        dest = install(Path(__file__).resolve().parents[2], Path.home())
        print(f"Opened {dest}. Choose the rinks you want to watch.")
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"IceMiceTV update could not finish. {error}")
