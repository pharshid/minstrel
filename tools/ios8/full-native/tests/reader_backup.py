#!/usr/bin/env python3
"""Read-only, paired-USB durable-data backup of the ordinary iOS 6 reader.

This is a verified copy with matching before/after inventories, not an atomic
app snapshot. Arrange a saved, quiescent app before capture. There are no device
write, installation, launch, pairing, or fallback-to-Documents operations.
"""
import argparse
import asyncio
from datetime import datetime, timezone
import hashlib
import json
import math
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import sys
import tempfile

from minstrel_usb import connect

BUNDLE = "local.dev.minstreltext"
MODEL = "iPad2,6"
OS = "6.1.3"
ROOTS = ("Documents", "Library/Application Support", "Library/Preferences",
         "Library/MinstrelTransfers")
IDENTITY_KEYS = ("bundle", "model", "os", "version", "build", "device_udid_sha256")
CHUNK = 65536
# iOS creates these container aliases to system preferences. Record their
# exact identities only; never follow, hash, copy, or recreate their targets.
OS_LINKS = {
    "Library/Preferences/.GlobalPreferences.plist":
        "/private/var/mobile/Library/Preferences/.GlobalPreferences.plist",
    "Library/Preferences/com.apple.PeoplePicker.plist":
        "/private/var/mobile/Library/Preferences/com.apple.PeoplePicker.plist",
}
_HEX40 = re.compile(r"[0-9a-f]{40}\Z")
_HEX64 = re.compile(r"[0-9a-f]{64}\Z")
_RESERVED = re.compile(r"(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)", re.I)


class BackupError(ValueError):
    """Only fixed, non-private diagnostic messages are used by this module."""


def require(condition, message):
    if not condition:
        raise BackupError(message)


def _component(name):
    require(isinstance(name, str) and name not in ("", ".", "..") and
            not re.search(r'[/\\:\x00-\x1f<>|?*"]', name) and
            not name.endswith((" ", ".")) and not _RESERVED.match(name),
            "An entry cannot be represented safely in the host snapshot.")
    return name


def _relative(value):
    require(isinstance(value, str) and value and not value.startswith("/"),
            "Invalid relative snapshot path.")
    parts = value.split("/")
    require(all(_component(part) for part in parts), "Invalid snapshot path.")
    require(any(value == root or value.startswith(root + "/") for root in ROOTS),
            "Snapshot path is outside the durable-data roots.")
    return PurePosixPath(value)


def _expected(version, build):
    require(isinstance(version, str) and
            re.fullmatch(r"[0-9]+(?:\.[0-9]+){1,2}", version) and
            isinstance(build, str) and re.fullmatch(r"[0-9]+", build),
            "Expected version and build must be explicit numeric strings.")


def manifest_identity(value):
    require(isinstance(value, dict), "Invalid reader identity.")
    result = {key: value.get(key) for key in IDENTITY_KEYS}
    _expected(result["version"], result["build"])
    require(result["bundle"] == BUNDLE and result["model"] == MODEL and
            result["os"] == OS and isinstance(result["device_udid_sha256"], str) and
            _HEX64.fullmatch(result["device_udid_sha256"]),
            "Unexpected reader or paired-device identity.")
    return result


async def inspect_reader(dev, expected_version, expected_build):
    _expected(expected_version, expected_build)
    require((dev.model, dev.os) == (MODEL, OS), "Expected the paired development iPad.")
    serial = getattr(dev, "udid", None)
    require(isinstance(serial, str) and re.fullmatch(r"[0-9a-fA-F]{40}", serial),
            "Unrecognized paired-device identifier.")
    async with dev._services.installer(dev._device) as proxy:
        apps = await proxy.get_apps(application_type="User", bundle_identifiers=[BUNDLE])
    row = apps.get(BUNDLE, {})
    require(row.get("CFBundleIdentifier") == BUNDLE and
            row.get("CFBundleExecutable") == "NativeText" and
            (row.get("CFBundleShortVersionString"), row.get("CFBundleVersion")) ==
            (expected_version, expected_build),
            "Ordinary reader identity or expected version does not match.")
    return dict(bundle=BUNDLE, model=MODEL, os=OS, version=expected_version,
                build=expected_build,
                device_udid_sha256=hashlib.sha256(serial.lower().encode("ascii")).hexdigest())


def check_device_binding(identity, manifest):
    actual, recorded = manifest_identity(identity), manifest_identity(manifest)
    require(all(actual[key] == recorded[key] for key in
                ("bundle", "model", "os", "device_udid_sha256")),
            "Snapshot belongs to a different reader or paired device.")
    return True


def _metadata(info, path=None):
    require(isinstance(info, dict), "Invalid file metadata.")
    ordinary = info.get("st_ifmt") in ("S_IFDIR", "S_IFREG") and "LinkTarget" not in info
    os_link = info.get("st_ifmt") == "S_IFLNK" and path in OS_LINKS and info.get("LinkTarget") == OS_LINKS[path]
    require((ordinary or os_link) and type(info.get("st_size")) is int and info["st_size"] >= 0 and
            "st_mtime" in info,
            "Expected regular entries or an exact OS preference link with stable metadata.")
    result = {}
    for key, value in info.items():
        # A read may update access time. All other supplied attributes matter.
        if key == "st_atime":
            continue
        require(isinstance(key, str), "Invalid file metadata.")
        if isinstance(value, datetime):
            value = value.astimezone(timezone.utc).isoformat(timespec="microseconds")
        require(value is None or type(value) in (str, int, bool) or
                (type(value) is float and math.isfinite(value)),
                "Unsupported file metadata.")
        result[key] = value
    return result


async def _names(afc, path):
    names = await afc.listdir(path)
    require(isinstance(names, (list, tuple)), "Invalid directory inventory.")
    for name in names:
        _component(name)
    require(len({name.casefold() for name in names}) == len(names),
            "Directory entries collide on the host filesystem.")
    return sorted(names)


async def _remote_hash(afc, path):
    value = await afc.get_file_hash(path)
    require(isinstance(value, bytes) and len(value) == 20,
            "Invalid device file digest.")
    return value.hex()


async def collect_tree(afc):
    """Read the four fixed roots, including absent roots and empty directories."""
    top_info = _metadata(await afc.stat("/"))
    require(top_info["st_ifmt"] == "S_IFDIR", "Expected a container directory.")
    top = await _names(afc, "/")
    require("Documents" in top and "Library" in top,
            "Full ordinary-reader container access is required.")
    library_info = _metadata(await afc.stat("/Library"))
    require(library_info["st_ifmt"] == "S_IFDIR", "Expected a Library directory.")
    library = await _names(afc, "/Library")
    roots = [{"path": root, "present": root == "Documents" or root.split("/")[-1] in library}
             for root in ROOTS]
    directories, files, links, metadata = [], [], [], {}

    async def visit(path, depth=0):
        require(depth < 256, "Directory nesting exceeds the snapshot limit.")
        _relative(path)
        remote = "/" + path
        before = _metadata(await afc.stat(remote), path)
        require(path not in metadata, "Duplicate entry in snapshot inventory.")
        metadata[path] = before
        if before["st_ifmt"] == "S_IFDIR":
            directories.append(path)
            names = await _names(afc, remote)
            for name in names:
                await visit(path + "/" + name, depth + 1)
            require(_metadata(await afc.stat(remote)) == before,
                    "Directory changed during inventory.")
        elif before["st_ifmt"] == "S_IFLNK":
            links.append(dict(path=path, target=before["LinkTarget"]))
            require(_metadata(await afc.stat(remote), path) == before,
                    "OS preference link changed during inventory.")
        else:
            digest = await _remote_hash(afc, remote)
            require(_metadata(await afc.stat(remote)) == before,
                    "File changed during inventory.")
            files.append(dict(path=path, size=before["st_size"], remote_sha1=digest))

    for root in roots:
        if root["present"]:
            await visit(root["path"])
            require(metadata[root["path"]]["st_ifmt"] == "S_IFDIR",
                    "Expected a durable-data root directory.")
    # An absent optional root can appear after the initial parent listing.
    # Recheck both parent boundaries before accepting this inventory, so the
    # final scan cannot silently omit a newly created durable-data root.
    require(await _names(afc, "/") == top and await _names(afc, "/Library") == library and
            _metadata(await afc.stat("/")) == top_info and
            _metadata(await afc.stat("/Library")) == library_info,
            "Container root inventory changed during the scan.")
    return dict(roots=roots, directories=sorted(directories),
                files=sorted(files, key=lambda row: row["path"]),
                links=sorted(links, key=lambda row: row["path"]), tree_metadata=metadata)


def _validate_tree(value, complete=False):
    require(isinstance(value, dict), "Invalid snapshot inventory.")
    roots, directories, files = value.get("roots"), value.get("directories"), value.get("files")
    require(isinstance(roots, list) and len(roots) == len(ROOTS) and
            [r.get("path") if isinstance(r, dict) else None for r in roots] == list(ROOTS) and
            all(set(r) == {"path", "present"} and type(r["present"]) is bool for r in roots) and
            roots[0]["present"], "Invalid durable-data root inventory.")
    links = value.get("links", [])
    require(isinstance(directories, list) and isinstance(files, list) and isinstance(links, list),
            "Invalid snapshot file inventory.")
    paths = []
    link_targets = {}
    for link in links:
        require(isinstance(link, dict) and set(link) == {"path", "target"} and
                isinstance(link["path"], str) and link["path"] in OS_LINKS and
                link["target"] == OS_LINKS[link["path"]],
                "Unrecognized OS preference link in snapshot.")
        paths.append(link["path"])
        link_targets[link["path"]] = link["target"]
    for path in directories:
        _relative(path)
        paths.append(path)
    for row in files:
        required = {"path", "size", "remote_sha1"} | ({"sha256"} if complete else set())
        require(isinstance(row, dict) and set(row) == required and
                type(row["size"]) is int and row["size"] >= 0 and
                isinstance(row["remote_sha1"], str) and _HEX40.fullmatch(row["remote_sha1"]),
                "Invalid snapshot file record.")
        _relative(row["path"])
        if complete:
            require(isinstance(row["sha256"], str) and _HEX64.fullmatch(row["sha256"]),
                    "Invalid snapshot SHA-256.")
        paths.append(row["path"])
    require(len({path.casefold() for path in paths}) == len(paths),
            "Duplicate or colliding snapshot paths.")
    present = {row["path"] for row in roots if row["present"]}
    require(all(any(path == root or path.startswith(root + "/") for root in present)
                for path in paths) and present.issubset(set(directories)),
            "Snapshot paths disagree with root inventory.")
    dirs = set(directories) | {"Library"}
    require(all(str(PurePosixPath(path).parent) in dirs | {"."} for path in paths),
            "Snapshot inventory omits a parent directory.")
    metadata = value.get("tree_metadata")
    require(isinstance(metadata, dict) and set(metadata) == set(paths) and
            all(isinstance(row, dict) and row.get("st_ifmt") ==
                ("S_IFDIR" if path in directories else "S_IFLNK" if path in link_targets else "S_IFREG") and
                "st_mtime" in row and
                (row.get("LinkTarget") == link_targets[path] if path in link_targets else "LinkTarget" not in row)
                for path, row in metadata.items()),
            "Snapshot metadata is incomplete.")
    if complete:
        require(type(value.get("schema")) is int and value["schema"] == 1 and
                value.get("status") == "complete" and
                value.get("consistency") ==
                {"atomic": False, "pre_post_match": True, "per_copy_verified": True},
                "Expected a completed verified snapshot.")
        manifest_identity(value)


def compare_tree(tree, manifest, ignore_mtime=False):
    """Compare every captured path and byte digest; only mtime may be ignored."""
    require(type(ignore_mtime) is bool, "Invalid metadata comparison mode.")
    _validate_tree(tree)
    _validate_tree(manifest, complete=True)
    require(tree["roots"] == manifest["roots"] and
            set(tree["directories"]) == set(manifest["directories"]),
            "Durable-data directory inventory changed.")
    require({row["path"]: row["target"] for row in tree.get("links", [])} ==
            {row["path"]: row["target"] for row in manifest.get("links", [])},
            "OS preference link inventory changed.")
    recorded = {row["path"]: {key: row[key] for key in ("path", "size", "remote_sha1")}
                for row in manifest["files"]}
    current = {row["path"]: row for row in tree["files"]}
    require(recorded == current, "Durable-data file set or contents changed.")
    for path, before in manifest["tree_metadata"].items():
        after = tree["tree_metadata"][path]
        if ignore_mtime:
            before = {key: value for key, value in before.items() if key != "st_mtime"}
            after = {key: value for key, value in after.items() if key != "st_mtime"}
        require(before == after, "Durable-data file metadata changed.")
    return dict(files=len(current), bytes=sum(row["size"] for row in current.values()),
                roots=sum(row["present"] for row in tree["roots"]),
                links=len(tree.get("links", [])), mtime_ignored=ignore_mtime)


async def compare_current_tree(afc, manifest, ignore_mtime=False):
    return compare_tree(await collect_tree(afc), manifest, ignore_mtime=ignore_mtime)


def _reparse(info):
    return bool(getattr(info, "st_file_attributes", 0) & 0x400)


def _local(root, relative):
    parts = _relative(relative).parts
    path = root
    root_info = path.lstat()
    require(stat.S_ISDIR(root_info.st_mode) and not _reparse(root_info),
            "Expected a regular snapshot directory.")
    for index, part in enumerate(parts):
        path = path / part
        try:
            info = path.lstat()
            mode = info.st_mode
        except FileNotFoundError:
            continue
        require(not stat.S_ISLNK(mode) and not _reparse(info) and
                (stat.S_ISDIR(mode) or stat.S_ISREG(mode)),
                "Host snapshot contains an unsafe entry.")
        if index < len(parts) - 1:
            require(stat.S_ISDIR(mode), "Host snapshot parent is not a directory.")
    return path


def _hash_local(path):
    before = path.lstat()
    require(stat.S_ISREG(before.st_mode) and not _reparse(before), "Expected a regular host file.")
    sha256, sha1 = hashlib.sha256(), hashlib.sha1()
    size = 0
    with path.open("rb") as stream:
        opened = os.fstat(stream.fileno())
        require((opened.st_dev, opened.st_ino) == (before.st_dev, before.st_ino),
                "Host file changed before verification.")
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            sha256.update(block)
            sha1.update(block)
            size += len(block)
    after = path.lstat()
    require((before.st_dev, before.st_ino, before.st_size, before.st_mtime_ns) ==
            (after.st_dev, after.st_ino, after.st_size, after.st_mtime_ns) and size == before.st_size,
            "Host file changed during verification.")
    return dict(size=size, sha256=sha256.hexdigest(), sha1=sha1.hexdigest())


def _verify_host(snapshot, manifest):
    expected_files = {row["path"]: row for row in manifest["files"]}
    expected_dirs = set(manifest["directories"]) | {
        str(parent) for path in expected_files for parent in PurePosixPath(path).parents
        if str(parent) != "."}
    expected_dirs |= {str(parent) for path in manifest["directories"]
                      for parent in PurePosixPath(path).parents if str(parent) != "."}
    actual_files, actual_dirs = set(), set()

    def walk(directory):
        for entry in directory.iterdir():
            info = entry.lstat()
            mode = info.st_mode
            relative = entry.relative_to(snapshot).as_posix()
            require(not stat.S_ISLNK(mode) and not _reparse(info),
                    "Host snapshot contains a symbolic link or reparse point.")
            if stat.S_ISDIR(mode):
                actual_dirs.add(relative)
                walk(entry)
            else:
                require(stat.S_ISREG(mode), "Host snapshot contains an irregular file.")
                actual_files.add(relative)

    walk(snapshot)
    require(actual_files == set(expected_files) and actual_dirs == expected_dirs,
            "Host snapshot inventory differs from the verified copy.")
    for path, row in expected_files.items():
        value = _hash_local(_local(snapshot, path))
        require(value == dict(size=row["size"], sha256=row["sha256"], sha1=row["remote_sha1"]),
                "Host snapshot digest differs from the verified copy.")


async def capture(afc, snapshot, identity, seed_dir=None, confirm_identity=None):
    """Capture into a newly created empty private directory; return its manifest.

    The real-device caller must first verify identity and use full-container
    House Arrest. confirm_identity, when supplied, rechecks that identity before
    manifest publication. Failed captures retain partial files without a manifest.
    """
    identity = manifest_identity(identity)
    snapshot = Path(snapshot).absolute()
    snapshot_info = snapshot.lstat()
    require(stat.S_ISDIR(snapshot_info.st_mode) and not _reparse(snapshot_info) and not any(snapshot.iterdir()),
            "Capture requires a new empty private directory.")
    seed = Path(seed_dir).absolute() if seed_dir is not None else None
    if seed is not None:
        seed_info = seed.lstat()
        require(stat.S_ISDIR(seed_info.st_mode) and not _reparse(seed_info),
                "Expected a regular seed directory.")
    before = await collect_tree(afc)
    _validate_tree(before)
    for directory in before["directories"]:
        _local(snapshot, directory).mkdir(parents=True, exist_ok=True)
    records = []
    for row in before["files"]:
        remote = "/" + row["path"]
        require(_metadata(await afc.stat(remote)) == before["tree_metadata"][row["path"]],
                "File changed before copying.")
        target = _local(snapshot, row["path"])
        candidate = _local(seed, row["path"]) if seed is not None else None
        saved = None
        if candidate is not None and candidate.is_file():
            saved = _hash_local(candidate)
            if (saved["size"], saved["sha1"]) != (row["size"], row["remote_sha1"]):
                saved = None
        if saved is not None:
            with candidate.open("rb") as source, target.open("xb") as output:
                shutil.copyfileobj(source, output, length=1024 * 1024)
                output.flush()
                os.fsync(output.fileno())
        else:
            handle = await afc.fopen(remote, "r")
            try:
                with target.open("xb") as output:
                    count = 0
                    while count < row["size"]:
                        block = await afc.fread(handle, min(CHUNK, row["size"] - count))
                        require(isinstance(block, bytes) and 0 < len(block) <= row["size"] - count,
                                "Device file read was incomplete.")
                        output.write(block)
                        count += len(block)
                    output.flush()
                    os.fsync(output.fileno())
            finally:
                await afc.fclose(handle)
        local = _hash_local(target)
        require((local["size"], local["sha1"]) == (row["size"], row["remote_sha1"]) and
                (saved is None or local["sha256"] == saved["sha256"]),
                "Copied file does not match the device digest.")
        require(_metadata(await afc.stat(remote)) == before["tree_metadata"][row["path"]],
                "File changed during copying.")
        records.append(dict(row, sha256=local["sha256"]))
    manifest = dict(identity, schema=1, status="complete", roots=before["roots"],
                    directories=before["directories"], files=records, links=before["links"],
                    tree_metadata=before["tree_metadata"],
                    consistency=dict(atomic=False, pre_post_match=True, per_copy_verified=True))
    await compare_current_tree(afc, manifest)
    if confirm_identity is not None:
        require(await confirm_identity() == identity, "Reader identity changed during capture.")
    # Verify host bytes after the last asynchronous callback as well.
    _verify_host(snapshot, manifest)
    pending = snapshot / ".manifest-pending.json"
    with pending.open("x", encoding="utf-8", newline="\n") as output:
        json.dump(manifest, output, ensure_ascii=False, sort_keys=True, indent=2)
        output.write("\n")
        output.flush()
        os.fsync(output.fileno())
    require(not (snapshot / "manifest.json").exists(), "Snapshot manifest already exists.")
    pending.replace(snapshot / "manifest.json")
    return manifest


async def main(argv=None):
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--output-parent", type=Path, required=True)
    cli.add_argument("--expected-version", required=True)
    cli.add_argument("--expected-build", required=True)
    cli.add_argument("--udid")
    cli.add_argument("--seed-dir", type=Path)
    args = cli.parse_args(argv)
    _expected(args.expected_version, args.expected_build)
    os.umask(0o077)
    output_info = args.output_parent.lstat()
    require(stat.S_ISDIR(output_info.st_mode) and not _reparse(output_info),
            "Expected an existing private output directory.")
    async with connect(args.udid) as dev:
        async def identify():
            return await inspect_reader(dev, args.expected_version, args.expected_build)
        identity = await identify()
        # A denied full-container request is an error. Never retry as Documents.
        async with await dev._services.house.create(
                lockdown=dev._device, bundle_id=BUNDLE, documents_only=False) as afc:
            snapshot = Path(tempfile.mkdtemp(prefix="reader-backup-", dir=args.output_parent))
            manifest = await capture(afc, snapshot, identity, seed_dir=args.seed_dir,
                                     confirm_identity=identify)
    print("Verified durable-data snapshot: %d files, %d bytes, %d present roots; %d OS links recorded." %
          (len(manifest["files"]), sum(row["size"] for row in manifest["files"]),
           sum(row["present"] for row in manifest["roots"]), len(manifest.get("links", []))))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(asyncio.run(main()))
    except BackupError as error:
        print("Backup incomplete: " + str(error), file=sys.stderr)
        sys.exit(1)
    except Exception as error:
        # Library/OS exceptions can contain private device paths or stored text.
        print("Backup incomplete during device or host operation (" + type(error).__name__ + ").",
              file=sys.stderr)
        sys.exit(1)
