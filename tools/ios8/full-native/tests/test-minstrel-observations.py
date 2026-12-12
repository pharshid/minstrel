"""Offline foreground observation contracts. No device tools, USB or network."""
import asyncio
import hashlib
import itertools
import json
from pathlib import Path
import plistlib
import struct
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import AsyncMock, MagicMock, patch

import minstrel as client


SPECS = {s["name"]: s for s in client.SUITES}
SESSION = "checks-session"
REQUEST = dict(version=client.VERSION, suite="preview-page", id="00000000-0000-4000-8000-000000000001")
IDLE = dict(session=SESSION, pid=42, version=client.VERSION, sequence=1, busy=False, blocked=False)
BUSY = dict(IDLE, busy=True, id=REQUEST["id"], sequence=4)
AFTER = dict(BUSY, sequence=5)
OBSERVING = dict(REQUEST, session=SESSION, state="observing")
PNG = b"\x89PNG\r\n\x1a\n" + bytes(300)


def page_tiff(upper=True, lower=True, orientation=1):
    """Generate the classic iPad screenshot layout without private image data."""
    pixels = bytearray(b"\xfa\xf5\xeb\xff" * (1024 * 768))
    for enabled, tops in ((upper, (80, 105)), (lower, (130, 155))):
        if enabled:
            for top in tops:
                for y in range(top, top + 12):
                    start = 4 * (y * 1024 + 140)
                    pixels[start:start + 4 * 280] = b"\x23\x27\x29\xff" * 280
    offset = 8 + len(pixels)
    header = struct.pack(">2sHI", b"MM", 42, offset)
    values = offset + 2 + 13 * 12 + 4
    tags = [
        (256, 3, 1, 1024), (257, 3, 1, 768), (258, 3, 4, values),
        (259, 3, 1, 1), (262, 3, 1, 2), (273, 4, 24, values + 8),
        (274, 3, 1, orientation), (277, 3, 1, 4), (278, 3, 1, 32),
        (279, 4, 24, values + 104), (284, 3, 1, 1), (338, 3, 1, 1),
        (339, 3, 4, values + 200),
    ]
    table = b"".join(struct.pack(">HHII", k, t, n, v << 16 if t == 3 and n == 1 else v)
                     for k, t, n, v in tags)
    stride = 1024 * 4 * 32
    strips = struct.pack(">24I", *(8 + i * stride for i in range(24))) + struct.pack(">I", stride) * 24
    return (header + pixels + struct.pack(">H", len(tags)) + table + struct.pack(">I", 0) +
            b"\x00\x08" * 4 + strips + b"\x00\x01" * 4)


class ObservationTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.usb = SimpleNamespace(
            _device=object(), info=AsyncMock(return_value=dict(build=client.BUILD, version=client.VERSION)),
            listdir=AsyncMock(return_value=[]), read=AsyncMock(), write=AsyncMock(), rename=AsyncMock())
        self.service = MagicMock()
        self.screen = self.service.return_value.__aenter__.return_value
        self.screen.take_screenshot = AsyncMock(return_value=PNG)
        module = SimpleNamespace(ScreenshotService=self.service)
        self.use(patch.dict(sys.modules, {"pymobiledevice3.services.screenshot": module}))
        self.heartbeat = AsyncMock(return_value=BUSY)
        self.sleep = AsyncMock()
        # Patch only the client's clock so the asyncio event loop keeps its own.
        for key, value in {
            "time": SimpleNamespace(monotonic=itertools.count(0, .25).__next__),
            "asyncio": SimpleNamespace(sleep=self.sleep, wait_for=asyncio.wait_for),
            "heartbeat": self.heartbeat, "connect": None, "start": AsyncMock(side_effect=AssertionError),
            "uuid": SimpleNamespace(uuid4=lambda: REQUEST["id"]), "print": lambda *a, **kw: None,
        }.items():
            self.use(patch.object(client, key, value, create=True))

    def use(self, patcher):
        patcher.start()
        self.addCleanup(patcher.stop)

    def options(self, *names, enabled=True):
        argv = ["minstrel", "--output", str(self.root), "test"]
        if enabled:
            argv.append("--with-observations")
        with patch.object(sys, "argv", [*argv, *names]):
            return client.parse()

    def replies(self, *messages):
        # Validate which mailbox record was read as well as its contents.
        queue = iter(messages)

        async def read(name):
            expected, payload = next(queue)
            self.assertEqual(name, expected)
            return payload if isinstance(payload, bytes) else json.dumps(payload).encode()

        self.usb.read.side_effect = read

    def finished(self, result, name="preview-page", **overrides):
        raw = plistlib.dumps(result, fmt=plistlib.FMT_BINARY)
        filename = "minstrel-" + REQUEST["id"] + ".plist"
        receipt = dict(REQUEST, suite=name, session=SESSION, state="finished", report=filename,
                       sourceReport=SPECS[name]["report"], bytes=len(raw),
                       sha256=hashlib.sha256(raw).hexdigest())
        return (client.STATUS, dict(receipt, **overrides)), (filename, raw)

    async def execute(self, name="preview-page", enabled=True):
        return await client.execute(self.usb, SPECS[name], IDLE, self.root, self.options(name, enabled=enabled))

    async def test_observations_require_opt_in_before_queueing(self):
        self.heartbeat.return_value = IDLE
        names = [s["name"] for s in client.SUITES if s["group"] == "observation"]
        code = await client.dispatch(self.usb, self.options(*names, enabled=False), self.root)
        summary = json.loads((self.root / "summary.json").read_text())
        self.assertEqual(code, 2)
        self.assertEqual(summary["counts"], {"not_run": 13})
        self.assertTrue(all("--with-observations" in row["reason"] for row in summary["results"]))
        self.usb.write.assert_not_awaited()
        self.usb.rename.assert_not_awaited()
        self.service.assert_not_called()

    async def test_captured_preview_is_not_a_passing_test(self):
        self.heartbeat.side_effect = [IDLE, BUSY]
        # A previous request is ignored. The app can remain in observing state
        # through a slow USB read, but this request must capture exactly once.
        self.replies((client.STATUS, dict(OBSERVING, id="older")), (client.READY, BUSY),
                     (client.STATUS, OBSERVING), (client.READY, BUSY), (client.READY, AFTER),
                     (client.STATUS, OBSERVING), (client.STATUS, OBSERVING), (client.READY, AFTER),
                     *self.finished({"observationOnly": True, "preview": "page"}))
        code = await client.dispatch(self.usb, self.options("preview-page"), self.root)
        summary = json.loads((self.root / "summary.json").read_text())
        self.assertEqual(code, 2)
        self.assertEqual(summary["counts"], {"captured": 1})
        self.assertEqual(summary["results"][0]["screenSHA256"], hashlib.sha256(PNG).hexdigest())
        self.assertEqual(next(self.root.glob("*/screen.png")).read_bytes(), PNG)
        self.service.assert_called_once_with(self.usb._device)
        self.screen.take_screenshot.assert_awaited_once()
        self.service.return_value.__aexit__.assert_awaited_once()
        self.usb.rename.assert_awaited_once()

    async def final_page(self, image, model="iPad2,6", os_version="6.1.3"):
        name = "preview-page-last"
        self.usb.model, self.usb.os = model, os_version
        self.screen.take_screenshot.return_value = image
        self.heartbeat.side_effect = [IDLE, BUSY]
        status = dict(OBSERVING, suite=name)
        self.replies((client.STATUS, status), (client.READY, AFTER), (client.STATUS, status),
                     *self.finished({"observationOnly": True, "preview": "page-last",
                                     "defaultPagesKeepWholeGlyphsAndBlankMargins": True}, name))
        with tempfile.TemporaryDirectory(dir=self.root) as d:
            folder = Path(d)
            code = await client.dispatch(self.usb, self.options(name), folder)
            summary = json.loads((folder / "summary.json").read_text())
            result = summary["results"][0]
            self.assertEqual(result["screenSHA256"], hashlib.sha256(image).hexdigest())
            self.assertEqual(next(folder.glob("*/screen.*")).read_bytes(), image)
            return code, result

    async def test_last_page_requires_both_text_bands_despite_valid_layout_report(self):
        for upper, lower in ((False, False), (True, False), (False, True)):
            with self.subTest(upper=upper, lower=lower):
                code, result = await self.final_page(page_tiff(upper, lower))
                self.assertEqual((code, result["state"]), (1, "failed"))
                self.assertIn("lastPageInk", result["failed"])
                measurement = result["lastPageInk"]
                self.assertEqual(measurement["upper"]["darkPixels"], 6720 if upper else 0)
                self.assertEqual(measurement["lower"]["darkPixels"], 6720 if lower else 0)

    async def test_last_page_ink_is_supplementary_only(self):
        code, result = await self.final_page(page_tiff())
        self.assertEqual((code, result["state"]), (2, "captured"))
        self.assertEqual(result["lastPageInk"]["state"], "sufficient")
        self.assertEqual(result["lastPageInk"]["lower"]["inkRows"], 24)

    async def test_last_page_ignores_other_layouts_and_device_profiles(self):
        for image in (page_tiff(False, False, orientation=6), PNG, page_tiff()[:-1]):
            code, result = await self.final_page(image)
            self.assertEqual((code, result["state"]), (2, "captured"))
            self.assertEqual(result["lastPageInk"]["state"], "unassessed")
        for model, version in (("iPad2,5", "6.1.3"), ("iPad2,6", "8.4.1")):
            code, result = await self.final_page(page_tiff(False, False), model, version)
            self.assertEqual((code, result["state"]), (2, "captured"))
            self.assertNotIn("lastPageInk", result)

    def test_last_page_rejects_transparent_or_solid_pixels(self):
        raw = bytearray(page_tiff())
        raw[11] = 0
        self.assertEqual(client.last_page_ink(raw)["state"], "failed")
        raw[8:-370] = b"\0\0\0\xff" * (1024 * 768)
        self.assertEqual(client.last_page_ink(raw)["state"], "failed")

    async def test_library_capture_requires_catalog_observation(self):
        name = "library-observation"
        status = dict(OBSERVING, suite=name)
        self.replies((client.STATUS, status), (client.READY, AFTER), (client.STATUS, status),
                     *self.finished({"ok": True, "mode": "catalog-observation"}, name))
        self.assertEqual((await self.execute(name))["state"], "captured")

    async def test_tiff_byte_orders(self):
        for index, magic in enumerate((b"II*\0", b"MM\0*")):
            folder = self.root / str(index)
            folder.mkdir()
            image = magic + bytes(300)
            self.screen.take_screenshot.return_value = image
            self.replies((client.READY, AFTER), (client.STATUS, OBSERVING))
            digest = await client.capture(self.usb, REQUEST, SESSION, folder)
            self.assertEqual(digest, hashlib.sha256(image).hexdigest())
            self.assertEqual((folder / "screen.tiff").read_bytes(), image)

    async def test_stale_start_never_opens_screenshot_service(self):
        for tick in (None, IDLE, dict(BUSY, id="other"), dict(BUSY, session="other"),
                     dict(BUSY, version="old")):
            self.heartbeat.return_value = tick
            with self.subTest(tick=tick), self.assertRaisesRegex(RuntimeError, "foreground preview"):
                await client.capture(self.usb, REQUEST, SESSION, self.root)
        self.service.assert_not_called()

    async def test_stale_or_changed_heartbeat_discards_captured_bytes(self):
        for tick in (BUSY, dict(AFTER, sequence=2), IDLE, dict(AFTER, session="other"),
                     dict(AFTER, id="other"), dict(AFTER, version="old")):
            self.usb.read.return_value = json.dumps(tick).encode()
            with self.subTest(tick=tick), self.assertRaisesRegex(RuntimeError, "Lost foreground"):
                await client.capture(self.usb, REQUEST, SESSION, self.root)
            self.assertFalse(list(self.root.iterdir()))

    async def test_observing_receipt_must_still_match_after_screenshot(self):
        for key, value in {"session": "old", "id": "previous", "suite": "preview-image",
                           "version": "old", "state": "finished"}.items():
            self.replies((client.READY, AFTER), (client.STATUS, {**OBSERVING, key: value}))
            with self.subTest(key=key), self.assertRaisesRegex(RuntimeError, "Observation expired"):
                await client.capture(self.usb, REQUEST, SESSION, self.root)
            self.assertFalse(list(self.root.iterdir()))

    async def test_missing_or_unrecognized_image_fails_without_retry(self):
        self.screen.take_screenshot.return_value = b"unrecognized" + bytes(300)
        self.replies((client.STATUS, OBSERVING), (client.READY, AFTER), (client.STATUS, OBSERVING),
                     (client.STATUS, OBSERVING), (client.READY, AFTER),
                     *self.finished({"observationOnly": True, "preview": "page"}))
        result = await self.execute()
        self.assertEqual(result["state"], "failed")
        self.assertIn("screenshot", result["failed"])
        self.assertIn("Unexpected screenshot data", result["error"])
        self.screen.take_screenshot.assert_awaited_once()
        self.assertFalse(list(self.root.glob("*/screen.*")))

    async def test_wrong_view_fails_even_with_a_valid_screenshot(self):
        self.replies((client.STATUS, OBSERVING), (client.READY, AFTER), (client.STATUS, OBSERVING),
                     *self.finished({"observationOnly": True, "preview": "image"}))
        result = await self.execute()
        self.assertEqual(result["state"], "failed")
        self.assertIn("expectedView", result["failed"])

    async def test_finished_without_a_screenshot_fails(self):
        self.replies(*self.finished({"observationOnly": True, "preview": "page"}))
        result = await self.execute()
        self.assertEqual(result["state"], "failed")
        self.assertIn("screenshot", result["failed"])
        self.service.assert_not_called()

    async def test_wrong_process_cannot_finish_a_captured_request(self):
        self.replies((client.STATUS, OBSERVING), (client.READY, AFTER), (client.STATUS, OBSERVING),
                     *self.finished({"observationOnly": True, "preview": "page"}, session="old"))
        with self.assertRaisesRegex(RuntimeError, "another process"):
            await self.execute()
        self.assertFalse(list(self.root.glob("*/result.json")))


if __name__ == "__main__":
    unittest.main()
