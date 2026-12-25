#!/usr/bin/env python3
"""Gated, in-place ordinary-reader update for the paired classic iPad.

Only the two reviewed package digests given on the command line are accepted. A fresh complete
snapshot and successful host restore rehearsal are required before Upgrade.
There is no uninstall, device restore, signing change, pairing, launch, or
automatic retry. A separate normal launch follows only a complete receipt.
"""
import argparse
import asyncio
import copy
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import sys

import reader_backup as backup
import reader_restore as restore

# Reviewed digests, set from the required command-line options.
CANDIDATE = ROLLBACK = None
VERSION, BUILD = "0.39.1", "41"          # Installed before, and in the snapshot.
NEW_VERSION, NEW_BUILD = "0.40", "42"


class UpdateError(ValueError):
    """Fixed diagnostic codes without user data."""


def require(condition, code):
    if not condition:
        raise UpdateError(code)


def _json(path):
    try:
        _, _, _, data = restore._hash_file(path, collect=True)
        return restore._json_bytes(data)
    except Exception:
        raise UpdateError("invalid_host_report") from None


def _write(path, data):
    with path.open("xb") as stream:
        stream.write(data)
        stream.flush()
        os.fsync(stream.fileno())


def receipt(output, state):
    pending = output / ".receipt-pending.json"
    _write(pending, (json.dumps(state, sort_keys=True, indent=2) + "\n").encode())
    pending.replace(output / "receipt.json")


def verify_gate(snapshot, rehearsal):
    snapshot = restore._safe_host_path(snapshot)
    rehearsal = restore._safe_host_path(rehearsal)
    require(not (rehearsal / "failure.json").exists(), "rehearsal_has_failure_marker")
    require(not (rehearsal / ".report-pending.json").exists(), "rehearsal_not_published")
    manifest, digest = restore.verify_snapshot(snapshot)
    backup._validate_tree(manifest, complete=True)
    require((manifest["version"], manifest["build"]) == (VERSION, BUILD),
            "unexpected_snapshot_version")
    report = _json(rehearsal / "report.json")
    required = dict(schema=1, status="complete", scope="host-only",
                    snapshot_manifest_sha256=digest, snapshot_bundle=backup.BUNDLE,
                    device_udid_sha256=manifest["device_udid_sha256"],
                    complete_file_verification=True,
                    files_verified=len(manifest["files"]),
                    bytes_verified=sum(row["size"] for row in manifest["files"]),
                    directories_verified=len(manifest["directories"]),
                    native_reading_stores_verified=1, restored_reopens=2,
                    source_atomic=False, restored_to_device=False)
    require(all(type(report.get(key)) is type(value) and report.get(key) == value
                for key, value in required.items()), "rehearsal_gate_mismatch")
    native = [row for row in report.get("databases", [])
              if isinstance(row, dict) and row.get("path") == "Documents/native-reading.sqlite"]
    require(len(native) == 1 and native[0].get("native_schema5_recovery") is True
            and native[0].get("restored_reopens") == 2, "native_store_rehearsal_missing")
    # Recheck the independently restored raw bytes. The success report alone
    # cannot authorize deployment if its corresponding copy was later damaged.
    raw_manifest, raw_digest = restore.verify_snapshot(rehearsal / "raw")
    require(raw_digest == digest and raw_manifest == manifest, "rehearsal_raw_copy_mismatch")
    return manifest, digest


def _package(path, expected, version, build):
    require(isinstance(expected, str) and len(expected) == 64, "reviewed_digest_missing")
    path = restore._safe_host_path(path)
    data = path.read_bytes()
    require(hashlib.sha256(data).hexdigest() == expected, "package_digest_mismatch")
    spec = importlib.util.spec_from_file_location(
        "reader_delivery", Path(__file__).with_name("verify-ios6-delivery.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    result = module.check(path, False, version, build)
    require(result["sha256"] == expected and result["bundle"] == backup.BUNDLE,
            "package_verification_failed")
    # The installer uses the exact verified bytes retained in memory.
    return data


def prepare(snapshot, rehearsal, candidate, rollback, output):
    output = restore._safe_host_path(output, existing=False)
    require(not output.exists(), "output_already_exists")
    snapshot = restore._safe_host_path(snapshot)
    rehearsal = restore._safe_host_path(rehearsal)
    require(not any(restore._inside(output, root) or restore._inside(root, output)
                    for root in (snapshot, rehearsal)), "output_overlaps_backup")
    manifest, digest = verify_gate(snapshot, rehearsal)
    package = _package(candidate, CANDIDATE, NEW_VERSION, NEW_BUILD)
    prior = _package(rollback, ROLLBACK, VERSION, BUILD)
    output.mkdir(mode=0o700)
    _write(output / "candidate-reader.ipa", package)
    _write(output / "rollback-reader.ipa", prior)
    require((output / "candidate-reader.ipa").read_bytes() == package and
            (output / "rollback-reader.ipa").read_bytes() == prior,
            "retained_package_mismatch")
    state = dict(schema=1, status="prepared", phase="host-gates-passed",
                 bundle=backup.BUNDLE, version=NEW_VERSION, build=NEW_BUILD,
                 previous_version=VERSION, previous_build=BUILD,
                 device_udid_sha256=manifest["device_udid_sha256"],
                 snapshot_manifest_sha256=digest, candidate_sha256=CANDIDATE,
                 rollback_sha256=ROLLBACK, installer_complete=False,
                 preinstall_data_verified=False, postinstall_data_verified=False,
                 uninstalled=False, restored_to_device=False, launched=False,
                 files_verified=len(manifest["files"]),
                 bytes_verified=sum(row["size"] for row in manifest["files"]))
    receipt(output, state)
    return dict(snapshot=snapshot, rehearsal=rehearsal, output=output,
                manifest=manifest, manifest_digest=digest, package=package, state=state)


def verify_postinstall_tree(tree, manifest):
    """Keep strict data comparison, allowing only known OS-link birthtime renewal.

    The installer can recreate these two system preference references. Their
    exact paths and targets remain mandatory, and neither input is modified.
    Missing/added birthtime fields and all other metadata differences still
    fail the normal comparison; modification time keeps its existing exception.
    """
    backup._validate_tree(tree)
    backup._validate_tree(manifest, complete=True)
    compared = copy.deepcopy(tree)
    before_links = {row["path"]: row["target"] for row in manifest.get("links", [])}
    after_links = {row["path"]: row["target"] for row in tree.get("links", [])}
    changes = []
    recreated = 0
    for path, target in backup.OS_LINKS.items():
        if before_links.get(path) != target or after_links.get(path) != target:
            continue
        before = manifest["tree_metadata"][path]
        after = tree["tree_metadata"][path]
        fields = {
            field: dict(before=before[field], after=after[field])
            for field in ("st_mtime", "st_birthtime")
            if field in before and field in after and before[field] != after[field]
        }
        if "st_birthtime" in fields:
            require(type(before["st_birthtime"]) is type(after["st_birthtime"]) and
                    type(before["st_birthtime"]) in (str, int, float),
                    "os_preference_link_birthtime_invalid")
            compared["tree_metadata"][path]["st_birthtime"] = before["st_birthtime"]
            recreated += 1
        if fields:
            changes.append(dict(path=path, target=target, changes=fields))
    result = backup.compare_tree(compared, manifest, ignore_mtime=True)
    return dict(result, os_preference_links_with_metadata_changes=len(changes),
                os_preference_link_birthtimes_recreated=recreated,
                os_preference_link_metadata_changes=changes)


async def perform(dev, prepared):
    manifest, state = prepared["manifest"], prepared["state"]
    output = prepared["output"]
    require(state.get("status") == "prepared" and state.get("phase") == "host-gates-passed"
            and state.get("installer_complete") is False
            and state.get("preinstall_data_verified") is False
            and state.get("postinstall_data_verified") is False,
            "prepared_update_already_attempted")
    state.update(status="running", phase="device-verification-started")
    receipt(output, state)
    identity = await backup.inspect_reader(dev, VERSION, BUILD)
    backup.check_device_binding(identity, manifest)
    async with await dev._services.house.create(
            lockdown=dev._device, bundle_id=backup.BUNDLE, documents_only=False) as afc:
        await backup.compare_current_tree(afc, manifest)
    # Revalidate the retained source backup immediately before the mutation.
    _, digest = restore.verify_snapshot(prepared["snapshot"])
    require(digest == prepared["manifest_digest"], "snapshot_changed_before_upgrade")
    require(hashlib.sha256(prepared["package"]).hexdigest() == CANDIDATE,
            "package_changed_before_upgrade")
    for name, expected in (("candidate-reader.ipa", CANDIDATE), ("rollback-reader.ipa", ROLLBACK)):
        _, actual, _, _ = restore._hash_file(output / name)
        require(actual == expected, "retained_package_changed_before_upgrade")
    state.update(phase="preinstall-data-verified", preinstall_data_verified=True)
    receipt(output, state)
    state.update(status="running", phase="installation-requested")
    receipt(output, state)
    try:
        async with dev._services.installer(dev._device) as installer:
            # Uses minstrel_usb's classic-safe 8192-byte upload override.
            await asyncio.wait_for(
                installer.install_from_bytes(prepared["package"], cmd="Upgrade"), 150)
    except Exception as error:
        state.update(status="outcome-unknown", phase="installation-outcome-unknown",
                     error_type=type(error).__name__)
        receipt(output, state)
        raise UpdateError("installation_outcome_unknown_do_not_retry_blindly") from None
    state.update(phase="installer-complete", installer_complete=True)
    receipt(output, state)
    try:
        identity = await backup.inspect_reader(dev, NEW_VERSION, NEW_BUILD)
        backup.check_device_binding(identity, manifest)
        async with await dev._services.house.create(
                lockdown=dev._device, bundle_id=backup.BUNDLE, documents_only=False) as afc:
            tree = await backup.collect_tree(afc)
            # Retain exact contents and inventories, with the narrowly scoped
            # installer metadata exceptions recorded in the private receipt.
            result = verify_postinstall_tree(tree, manifest)
        state.update(status="complete", phase="postinstall-data-verified",
                     postinstall_data_verified=True, data_verification=result)
        receipt(output, state)
        return state
    except Exception as error:
        state.update(status="needs-review", phase="postinstall-data-not-verified",
                     error_type=type(error).__name__)
        receipt(output, state)
        raise UpdateError("postinstall_verification_failed_do_not_launch") from None


async def main(argv=None):
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--snapshot", type=Path, required=True)
    cli.add_argument("--rehearsal", type=Path, required=True)
    cli.add_argument("--candidate", type=Path, required=True)
    cli.add_argument("--rollback", type=Path, required=True)
    cli.add_argument("--candidate-sha256", required=True)
    cli.add_argument("--rollback-sha256", required=True)
    cli.add_argument("--output", type=Path, required=True)
    cli.add_argument("--udid", required=True)
    args = cli.parse_args(argv)
    os.umask(0o077)
    global CANDIDATE, ROLLBACK
    CANDIDATE, ROLLBACK = args.candidate_sha256, args.rollback_sha256
    prepared = prepare(args.snapshot, args.rehearsal, args.candidate, args.rollback, args.output)
    async with backup.connect(args.udid) as dev:
        state = await perform(dev, prepared)
    print("Ordinary reader upgraded in place; %d files and %d bytes verified before launch."
          % (state["files_verified"], state["bytes_verified"]))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(asyncio.run(main()))
    except (UpdateError, backup.BackupError, restore.RestoreError) as error:
        print("Reader update stopped: " + str(error), file=sys.stderr)
        sys.exit(1)
    except Exception as error:
        print("Reader update stopped during host or device operation (" +
              type(error).__name__ + "); inspect the private receipt before any retry.",
              file=sys.stderr)
        sys.exit(1)
