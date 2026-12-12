#!/usr/bin/env python3
"""Prepare the synthetic transfer or run an explicit paired iPad reading check."""
import argparse
import asyncio
from datetime import datetime
import hashlib
import io
import math
import os
from pathlib import Path
import plistlib
import time
from uuid import UUID
import zipfile

REFERENCE = "c4df41eab7987b2ce904d59a0dca1e057448047e7ce868193c544c80590bc99a"
EXPECTED = "e5425ea89f705f4da906edd30a5f9c4ef7c54582e727756f8a70924f3dd164fe"


# Mirror RBOnlineLiveValidation's private report. Failed checks can stop at
# any stage. A pass has to prove every stage, including cleanup and reuse.
LIVE_FIELDS = {"startedAt", "finishedAt", "phase", "ok", "checks", "timings", "counts"}
LIVE_PHASES = {
    "approval", "catalog", "selection", "prepare", "cold", "artwork", "chapter",
    "narration", "adjacent", "back", "preview", "primed", "cancelled", "timedOut", "passed",
}
LIVE_CHECKS = {
    "approved", "catalog", "uniqueReadAlong", "coldPinned", "coldTitle", "coldIndex",
    "titleImagePending", "imageMaterialized", "imageRendered", "adjacentSpine",
    "firstChapterMapped", "currentAudioPrepared", "adjacentWarmed", "adjacentChapterMapped",
    "adjacentAudioPrepared", "returnedToFirstChapter", "cachedNavigationWithoutRequests",
    "preparedForward", "preparedReturn",
    "coldCacheReleased", "previewPinned", "previewIndexed", "primedTitle",
    "previewReusedWithoutRequests", "previewCacheReleased", "newPreviewsReleased",
}
LIVE_TIMINGS = {
    "catalogSeconds", "coldOpenSeconds", "coldRenderSeconds", "titleImageSeconds",
    "firstChapterSeconds", "currentAudioSeconds", "bothTracksCachedSeconds",
    "adjacentChapterSeconds", "adjacentAudioSeconds", "backRenderSeconds",
    "prepareAdjacentTextSeconds", "preparedForwardSeconds", "preparedBackSeconds",
    "catalogPreparationSeconds", "primedOpenSeconds", "primedRenderSeconds",
}
LIVE_COUNTS = {
    "coldTitlePayloadBytes", "primedTitlePayloadBytes", "firstChapterCharacters",
    "firstChapterCues", "adjacentChapterCues", "coldPayloadBytes", "coldRequests",
    "previewPayloadBytes", "previewRequests",
}


class _UniqueKeys(dict):
    def __setitem__(self, key, value):
        if key in self:
            raise ValueError("Duplicate report key")
        super().__setitem__(key, value)


def _read_plist(data):
    # Parser exceptions can contain raw input. Never forward their messages.
    try:
        return plistlib.loads(data, dict_type=_UniqueKeys)
    except Exception:
        raise ValueError("Unreadable online report") from None


def _health_run_id(report):
    value = report.get("runID") if isinstance(report, dict) else None
    if type(value) is str and len(value) == 36:
        try:
            identifier = UUID(value)
        except ValueError:
            return None
        if identifier.int and str(identifier) == value.lower():
            return identifier


def _health_summary(report):
    # The private, on-device check includes its origin and a fresh UUID.
    # Neither is needed by anyone reading the exported result.
    fields = {"runID", "origin", "ok", "startedAt", "finishedAt", "trustStoreModified", "normalSystemTrust"}
    if (not _health_run_id(report) or report.keys() != fields or
            report["origin"] != "https://192.168.137.1:18443" or
            report["trustStoreModified"] is not False or
            type(report["startedAt"]) is not datetime or type(report["finishedAt"]) is not datetime or
            report["finishedAt"] < report["startedAt"]):
        raise ValueError("Unexpected Storyteller health report")
    phase = report["normalSystemTrust"]
    if (not isinstance(phase, dict) or
            phase.keys() != {"healthy", "httpStatus", "bytes", "explicitAnchorEvaluated", "explicitAnchorSucceeded"} or
            phase["explicitAnchorEvaluated"] is not False or phase["explicitAnchorSucceeded"] is not False or
            type(phase["healthy"]) is not bool or type(report["ok"]) is not bool or
            type(phase["httpStatus"]) is not int or type(phase["bytes"]) is not int):
        raise ValueError("Unexpected Storyteller health details")
    if not (report["ok"] and phase["healthy"] and phase["httpStatus"] == 200 and 1 <= phase["bytes"] <= 4096):
        raise RuntimeError("The iPad did not confirm Storyteller health with system trust")
    return {"ok": True, "trustStoreModified": False,
            "normalSystemTrust": {"healthy": True, "httpStatus": 200, "bytes": phase["bytes"]}}


def _validate_live(report):
    def require(valid):
        if not valid:
            raise ValueError("Unexpected live report")

    require(isinstance(report, dict) and report.keys() == LIVE_FIELDS)
    start, finish = report["startedAt"], report["finishedAt"]
    require(type(start) is datetime and type(finish) is datetime and start <= finish)
    ok, phase = report["ok"], report["phase"]
    require(type(ok) is bool and type(phase) is str and phase in LIVE_PHASES and ok == (phase == "passed"))
    checks, timings, counts = report["checks"], report["timings"], report["counts"]
    for group, allowed in ((checks, LIVE_CHECKS), (timings, LIVE_TIMINGS), (counts, LIVE_COUNTS)):
        require(isinstance(group, dict))
        if not ok and group is checks and phase in ("cancelled", "timedOut"):
            allowed = allowed | {"cleanupCompleted"}
            require(checks.get("cleanupCompleted", False) is False)
        require(group.keys() == allowed if ok else group.keys() <= allowed)
    require(all(type(v) is bool and (v or not ok) for v in checks.values()))
    require(all(type(v) is int and 0 <= v < 2**64 for v in counts.values()))
    require(all((type(v) is float and math.isfinite(v) and v >= 0) or
                (type(v) is int and 0 <= v < 2**64) for v in timings.values()))
    if ok:
        require(all(counts.values()) and counts["firstChapterCharacters"] > 100 and
                counts["firstChapterCues"] == 106 and counts["adjacentChapterCues"] == 64)
        require(counts["coldTitlePayloadBytes"] < counts["coldPayloadBytes"] <= 32 * 1024**2 + 1 and
                counts["primedTitlePayloadBytes"] == counts["previewPayloadBytes"] <= 32 * 1024**2 + 1)
        require(timings["coldOpenSeconds"] <= timings["coldRenderSeconds"] and
                timings["primedOpenSeconds"] <= timings["primedRenderSeconds"] and
                timings["currentAudioSeconds"] <= timings["bothTracksCachedSeconds"])


def _previous_finish(data):
    # Compare device timestamps, not the host clock. A damaged old result
    # should never block a new run or expose anything in the old file.
    if data:
        try:
            old = _read_plist(data)
        except ValueError:
            return None
        if isinstance(old, dict) and type(old.get("finishedAt")) is datetime:
            return old["finishedAt"]


def make(source, destination):
    data = source.read_bytes()
    if hashlib.sha256(data).hexdigest() != REFERENCE:
        raise ValueError("Expected the synthetic Minstrel-reference-fixture.epub only")
    output = io.BytesIO()
    with zipfile.ZipFile(io.BytesIO(data)) as src, zipfile.ZipFile(output, "w") as archive:
        for member in sorted(src.infolist(), key=lambda item: item.filename.endswith(".m4a")):
            archive.writestr(member, src.read(member))
        padding = zipfile.ZipInfo("epub/unused.bin", (2026, 12, 12, 20, 23, 16))
        padding.create_system = 3
        padding.external_attr = 0o600 << 16
        archive.writestr(padding, bytes(80 * 1024 * 1024))
    if hashlib.sha256(output.getbuffer()).hexdigest() != EXPECTED:
        raise ValueError("Synthetic package did not match the device fixture")
    with destination.open("xb") as f:
        f.write(output.getbuffer())


async def measure(destination, live=False, health=False):
    from minstrel_usb import connect
    from minstrel_classic import launch_online_fixture, launch_online_live
    if destination.exists() or not destination.parent.is_dir():
        raise ValueError("Choose an unused report name in an existing private directory")
    if health and live:
        raise ValueError("Select exactly one measurement")
    name = ("native-storyteller-connectivity.plist" if health else
            "native-online-live.plist" if live else "native-online-fixture.plist")
    async with connect() as device:
        if (device.model, device.os) != ("iPad2,6", "6.1.3"):
            raise ValueError("Expected the paired development iPad on iOS 6.1.3")
        old = await device.read(name) if name in await device.listdir() else None
        previous = _previous_finish(old) if live or health else None
        previous_id = None
        if health and old:
            try:
                previous_id = _health_run_id(_read_plist(old))
            except ValueError:
                pass
        await device._close_files()
        if health:
            from minstrel_classic import launch_storyteller_health
            await launch_storyteller_health(device._device)
        elif live:
            await launch_online_live(device._device)
            print("Approve the code displayed on the iPad in Storyteller on dev. Keep the code private.", flush=True)
        else:
            await launch_online_fixture(device._device)
        end = time.monotonic() + (120 if health else 900 if live else 150)
        while time.monotonic() < end:
            await asyncio.sleep(2)
            if name not in await device.listdir():
                continue
            data = await device.read(name)
            if old == data:
                continue
            result = _read_plist(data)
            if health:
                if previous_id and _health_run_id(result) == previous_id:
                    continue
                summary = _health_summary(result)
                if previous and (result["startedAt"] < previous or result["finishedAt"] <= previous):
                    continue
                result = summary
                data = plistlib.dumps(summary, fmt=plistlib.FMT_BINARY)
            elif live:
                _validate_live(result)
                if previous and (result["startedAt"] < previous or result["finishedAt"] <= previous):
                    continue
                # Save only decoded, validated fields. XML comments and other
                # unparsed bytes from a device have no place in this report.
                data = plistlib.dumps(result, fmt=plistlib.FMT_BINARY)
            with open(destination, "xb", opener=lambda path, flags: os.open(path, flags, 0o600)) as f:
                f.write(data)
            # iOS 6 otherwise reopens the prior process without new launch flags.
            # Let Checks finish its one-second result display before returning.
            await asyncio.sleep(2)
            if not result.get("ok"):
                raise RuntimeError("The online check did not pass. Inspect the private report.")
            if health:
                print("Storyteller health passed with iPad system trust (HTTP 200).")
                return
            if live:
                for group in ("timings", "counts"):
                    for key, value in sorted(result[group].items()):
                        print(key, round(value, 3))
                return
            for key in ("firstRenderSeconds", "primedRenderSeconds", "totalMbps", "diskVerifySeconds", "selected", "retries", "Mbps1", "Mbps2", "Mbps3"):
                print(key, round(result[key], 3))
            return
        raise TimeoutError("No fresh Storyteller health result" if health else "No fresh Wi-Fi fixture result")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    steps = parser.add_subparsers(dest="action", required=True)
    prepare = steps.add_parser("prepare")
    prepare.add_argument("reference", type=Path)
    prepare.add_argument("destination", type=Path)
    run = steps.add_parser("run")
    run.add_argument("destination", type=Path)
    health = steps.add_parser("health", help="Check Storyteller on dev using the iPad system trust store. No login.")
    health.add_argument("destination", type=Path)
    live = steps.add_parser("live", help="Read the pinned Moby Dick edition from Storyteller after device approval")
    live.add_argument("destination", type=Path)
    args = parser.parse_args()
    if args.action == "prepare":
        make(args.reference, args.destination)
    else:
        asyncio.run(measure(args.destination, live=args.action == "live", health=args.action == "health"))
