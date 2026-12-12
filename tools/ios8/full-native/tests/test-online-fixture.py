"""Offline contracts for the opt-in paired iPad runner. No USB, login or server."""
from contextlib import redirect_stdout, redirect_stderr
from datetime import datetime, timedelta
import importlib.util
import io
import itertools
import os
from pathlib import Path
import plistlib
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import AsyncMock, MagicMock, call, patch

spec = importlib.util.spec_from_file_location("online_fixture", Path(__file__).with_name("online-fixture.py"))
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)
LIVE = "native-online-live.plist"
SYNTHETIC = "native-online-fixture.plist"
START = datetime(2026, 12, 12, 10)
PRIVATE = "PRIVATE-CONTENT"


def report(start=START):
    checks = """approved catalog uniqueReadAlong coldPinned coldTitle coldIndex titleImagePending
        imageMaterialized imageRendered adjacentSpine firstChapterMapped currentAudioPrepared
        adjacentWarmed adjacentChapterMapped adjacentAudioPrepared returnedToFirstChapter
        cachedNavigationWithoutRequests coldCacheReleased previewPinned previewIndexed
        primedTitle previewReusedWithoutRequests previewCacheReleased newPreviewsReleased"""
    return dict(
        startedAt=start, finishedAt=start + timedelta(seconds=55), phase="passed", ok=True,
        checks=dict.fromkeys(checks.split(), True),
        timings=dict(catalogSeconds=0.1, coldOpenSeconds=1.5, coldRenderSeconds=2,
                     titleImageSeconds=0.25, firstChapterSeconds=0.3, currentAudioSeconds=2.1,
                     bothTracksCachedSeconds=3.0, adjacentChapterSeconds=0.3,
                     adjacentAudioSeconds=0.5, backRenderSeconds=0.1, catalogPreparationSeconds=1.3,
                     primedOpenSeconds=0, primedRenderSeconds=0.2),
        counts=dict(coldTitlePayloadBytes=980073, primedTitlePayloadBytes=980073,
                    firstChapterCharacters=12000, firstChapterCues=106, adjacentChapterCues=64,
                    coldPayloadBytes=21155135, coldRequests=17, previewPayloadBytes=980073,
                    previewRequests=6))


def failure(phase="approval"):
    return dict(startedAt=START, finishedAt=START, phase=phase, ok=False, checks={}, timings={}, counts={})


class OnlineRunnerTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.destination = Path(temp.name) / "report.plist"
        self.device = SimpleNamespace(model="iPad2,6", os="6.1.3", _device=object(),
                                      listdir=AsyncMock(), read=AsyncMock(), _close_files=AsyncMock())
        self.connect = MagicMock()
        self.connect.return_value.__aenter__.return_value = self.device
        self.launch = SimpleNamespace(launch_online_live=AsyncMock(), launch_online_fixture=AsyncMock())
        self.output = io.StringIO()
        for context in (
            patch.dict(sys.modules, {"minstrel_usb": SimpleNamespace(connect=self.connect),
                                     "minstrel_classic": self.launch}),
            patch.object(fixture, "asyncio", SimpleNamespace(sleep=AsyncMock())),
            patch.object(fixture, "time", SimpleNamespace(monotonic=itertools.count(0, 30).__next__)),
            redirect_stdout(self.output), redirect_stderr(self.output),
        ):
            context.__enter__()
            self.addCleanup(context.__exit__, None, None, None)

    async def run_reports(self, *messages, live=True):
        name = LIVE if live else SYNTHETIC
        self.device.listdir.side_effect = [[name] if data is not None else [] for data in messages]
        self.device.read.side_effect = [data for data in messages if data is not None]
        await fixture.measure(self.destination, live=live)

    async def test_live_success_rewrites_only_metrics(self):
        data = plistlib.dumps(report()).replace(b"</plist>", b"<!-- PRIVATE-CONTENT --></plist>")
        await self.run_reports(None, None, data)
        self.launch.launch_online_live.assert_awaited_once_with(self.device._device)
        self.launch.launch_online_fixture.assert_not_awaited()
        self.device._close_files.assert_awaited_once()
        self.device.read.assert_awaited_once_with(LIVE)
        self.assertEqual(plistlib.loads(self.destination.read_bytes()), report())
        self.assertNotIn(PRIVATE.encode(), self.destination.read_bytes())
        self.assertNotIn(PRIVATE, self.output.getvalue())
        self.assertIn("coldRequests 17", self.output.getvalue())
        if os.name == "posix":
            self.assertEqual(self.destination.stat().st_mode & 0o077, 0)

    async def test_valid_failure_saved_but_not_announced_as_success(self):
        for phase in ("approval", "catalog", "selection", "prepare", "cold", "artwork", "chapter",
                      "narration", "adjacent", "back", "preview", "primed", "cancelled", "timedOut"):
            with self.subTest(phase=phase):
                item = failure(phase)
                if phase == "timedOut":
                    item["checks"]["cleanupCompleted"] = False
                if phase == "catalog":
                    item["checks"].update(approved=True, catalog=False)
                    item["timings"]["catalogSeconds"] = 0.1
                with self.assertRaises(RuntimeError):
                    await self.run_reports(None, plistlib.dumps(item))
                self.assertEqual(plistlib.loads(self.destination.read_bytes()), item)
                self.destination.unlink()
        self.assertNotIn("catalogSeconds", self.output.getvalue())

    async def test_stale_results_ignored_until_new_run(self):
        previous = report(START - timedelta(minutes=5))
        old = plistlib.dumps(previous)
        await self.run_reports(old, old, plistlib.dumps(previous, fmt=plistlib.FMT_BINARY),
                               plistlib.dumps(report(START - timedelta(minutes=10))), plistlib.dumps(report()))
        self.assertEqual(self.device.read.await_args_list, [call(LIVE)] * 5)
        self.assertEqual(plistlib.loads(self.destination.read_bytes()), report())

    async def test_stale_timeout_never_publishes(self):
        self.device.listdir.return_value = [LIVE]
        self.device.read.return_value = plistlib.dumps(report())
        with self.assertRaises(TimeoutError):
            await fixture.measure(self.destination, live=True)
        self.assertFalse(self.destination.exists())

    async def test_wrong_device_fails_before_read_or_launch(self):
        for self.device.model, self.device.os in (("iPad2,5", "6.1.3"), ("iPad2,6", "6.1.4")):
            with self.assertRaises(ValueError):
                await fixture.measure(self.destination, live=True)
        self.device.listdir.assert_not_awaited()
        self.launch.launch_online_live.assert_not_awaited()
        self.assertFalse(self.destination.exists())

    async def test_no_overwriting(self):
        self.destination.write_bytes(b"keep")
        with self.assertRaises(ValueError):
            await fixture.measure(self.destination, live=True)
        self.connect.assert_not_called()
        self.assertEqual(self.destination.read_bytes(), b"keep")

    async def test_private_or_malformed_input_never_saved_or_echoed(self):
        payloads = [b"PRIVATE-CONTENT", plistlib.dumps([PRIVATE])]
        xml = plistlib.dumps(report())
        payloads.append(xml.replace(b"<key>ok</key>", b"<key>ok</key><string>PRIVATE-CONTENT</string><key>ok</key>"))
        payloads.append(xml.replace(b"<integer>17</integer>", b"<integer>PRIVATE-CONTENT</integer>"))
        for make in (report, failure):
            for group in (None, "checks", "timings", "counts"):
                item = make()
                dest = item if group is None else item[group]
                dest[PRIVATE] = True if group == "checks" else 1
                payloads.append(plistlib.dumps(item))
            for field in ("phase", "ok", "startedAt", "finishedAt", "checks", "timings", "counts"):
                payloads.append(plistlib.dumps(dict(make(), **{field: PRIVATE})))
        for data in payloads:
            with self.assertRaises(ValueError) as error:
                await self.run_reports(None, data)
            self.assertNotIn(PRIVATE, str(error.exception))
            self.assertNotIn(PRIVATE, self.output.getvalue())
            self.assertFalse(self.destination.exists())

    def test_pass_requires_every_measurement_and_every_check(self):
        for group in ("checks", "timings", "counts"):
            for key in report()[group]:
                with self.subTest(missing=key):
                    item = report()
                    del item[group][key]
                    with self.assertRaises(ValueError):
                        fixture._validate_live(item)
        for key in report()["checks"]:
            item = report()
            item["checks"][key] = False
            with self.assertRaises(ValueError):
                fixture._validate_live(item)

    def test_exact_types_ranges_and_consistency(self):
        for group, key, values in (
            (None, "ok", [1, False]), (None, "phase", ["back", ["passed"]]),
            (None, "finishedAt", [START - timedelta(seconds=1), 0]),
            ("checks", "approved", [1, 0.5]), ("checks", "cleanupCompleted", [False]),
            ("timings", "catalogSeconds", [True, -1, float("nan"), float("inf"), -float("inf")]),
            ("timings", "primedOpenSeconds", [5]),
            ("counts", "coldRequests", [False, 1.0, -1, 0, float("nan")]),
            ("counts", "firstChapterCues", [105]), ("counts", "adjacentChapterCues", [63]),
            ("counts", "primedTitlePayloadBytes", [1]), ("counts", "coldPayloadBytes", [1235991820]),
        ):
            for value in values:
                with self.subTest(field=key, value=value):
                    item = report()
                    dest = item if group is None else item[group]
                    dest[key] = value
                    with self.assertRaises(ValueError):
                        fixture._validate_live(item)
        for item in (failure("passed"), dict(failure(), checks={"cleanupCompleted": False}),
                     dict(failure("timedOut"), checks={"cleanupCompleted": True})):
            with self.assertRaises(ValueError):
                fixture._validate_live(item)

    async def test_synthetic_mode_keeps_existing_result_and_metrics(self):
        item = dict(ok=True, startedAt=START, finishedAt=START + timedelta(seconds=20),
                    firstRenderSeconds=1, primedRenderSeconds=0.25, totalMbps=41.5, diskVerifySeconds=2,
                    selected=3, retries=0, sampled=True, Mbps1=23.1, Mbps2=40.1, Mbps3=50.3)
        data = plistlib.dumps(item)
        await self.run_reports(None, data, live=False)
        self.launch.launch_online_fixture.assert_awaited_once_with(self.device._device)
        self.launch.launch_online_live.assert_not_awaited()
        self.device.read.assert_awaited_once_with(SYNTHETIC)
        self.assertEqual(self.destination.read_bytes(), data)
        self.assertIn("Mbps3 50.3", self.output.getvalue())
        self.assertNotIn("Approve", self.output.getvalue())


if __name__ == "__main__":
    unittest.main()
