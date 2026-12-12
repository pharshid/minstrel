#!/usr/bin/env python3
"""Offline companion checks. Replace the USB transport before each test."""
from contextlib import asynccontextmanager
import hashlib
import json
import os
from pathlib import Path
import plistlib
import stat
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from zipfile import ZipFile, ZipInfo

import companion


UDID = "12abcd34" * 5
PATH = "/private/var/mobile/Applications/12345678-9ABC-1234-ABCD-1234567890AB/MinstrelReturner.app"
BUNDLE = "local.dev.minstreltext.validation.returner"


class TimerTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.args = SimpleNamespace(action="install", udid=UDID, ipa=root / "timer.ipa",
                                    receipt=root / "receipt.json")
        self.package()
        self.installed = None
        self.actions = []
        self.usb = SimpleNamespace(udid=UDID, os="6.1.3", _device=object(),
                                   _services=SimpleNamespace(installer=self.installer))
        transport = patch.object(companion.minstrel_usb, "connect", self.connect)
        transport.start()
        self.addCleanup(transport.stop)

    def package(self, **edits):
        info = dict(companion.APP, CFBundlePackageType="APPL", MinimumOSVersion="6.1",
                    UIDeviceFamily=[2], CFBundleURLTypes=[{"CFBundleURLName": BUNDLE,
                                                          "CFBundleURLSchemes": ["minstrel371-away"]}])
        info.update(edits)
        with ZipFile(self.args.ipa, "w") as archive:
            for name, data in [("Info.plist", plistlib.dumps(info)),
                               ("MinstrelReturner", bytes.fromhex("cefaedfe0c0000000900000002000000"))]:
                item = ZipInfo("Payload/MinstrelReturner.app/" + name)
                item.external_attr = 0o100755 << 16
                archive.writestr(item, data)
        self.args.sha256 = hashlib.sha256(self.args.ipa.read_bytes()).hexdigest()

    @asynccontextmanager
    async def connect(self, udid):
        self.assertEqual(udid, self.args.udid)
        yield self.usb

    @asynccontextmanager
    async def installer(self, device):
        self.assertIs(device, self.usb._device)
        yield self

    async def get_apps(self, application_type, bundle_identifiers):
        self.assertEqual((application_type, bundle_identifiers), ("User", [BUNDLE]))
        return {} if self.installed is None else {BUNDLE: self.installed}

    async def install_from_bytes(self, data, cmd):
        self.assertEqual(cmd, "Install")
        self.assertEqual(data, self.args.ipa.read_bytes())
        self.assertEqual(self.receipt()["state"], "pending")
        self.actions.append(cmd)
        self.installed = dict(companion.APP, Path=PATH)

    async def uninstall(self, bundle):
        self.assertEqual(bundle, BUNDLE)
        self.actions.append("Uninstall")
        self.installed = None

    def receipt(self):
        return json.loads(self.args.receipt.read_bytes())

    async def test_round_trip(self):
        await companion.run(self.args)
        self.assertEqual(self.receipt()["state"], "installed")
        if os.name == "posix":
            self.assertEqual(stat.S_IMODE(self.args.receipt.stat().st_mode), 0o600)
        for private in (UDID, PATH):
            self.assertNotIn(private, self.args.receipt.read_text())
        self.args.action = "remove"
        await companion.run(self.args)
        self.assertEqual(self.receipt()["state"], "removed")
        self.installed = dict(companion.APP, Path=PATH)
        with self.assertRaises(ValueError):
            await companion.run(self.args)
        self.assertEqual(self.actions, ["Install", "Uninstall"])

    async def test_no_replacement_or_receipt_overwrite(self):
        self.installed = dict(companion.APP, Path=PATH)
        with self.assertRaises(ValueError):
            await companion.run(self.args)
        self.assertFalse(self.args.receipt.exists())
        self.installed = None
        self.args.receipt.write_text("existing")
        with self.assertRaises(FileExistsError):
            await companion.run(self.args)
        self.assertEqual(self.args.receipt.read_text(), "existing")
        self.assertEqual(self.actions, [])

    async def test_wrong_package(self):
        self.args.sha256 = "f" * 64
        with self.assertRaises(ValueError):
            await companion.run(self.args)
        for edits in (dict(CFBundleIdentifier="local.dev.minstreltext.validation"),
                      dict(CFBundleVersion="39"), dict(CFBundleURLTypes=[]),
                      dict(CFBundleShortVersionString="0.38"), dict(UIFileSharingEnabled=True)):
            self.package(**edits)
            with self.subTest(edits=edits), self.assertRaises(ValueError):
                await companion.run(self.args)
        self.assertFalse(self.args.receipt.exists())
        self.assertEqual(self.actions, [])

    async def test_refuse_mismatched_target(self):
        self.usb.udid = "f" * 40
        with self.assertRaises(ValueError):
            await companion.run(self.args)
        self.assertEqual(self.actions, [])

    async def test_removal_requires_same_device_digest_build_and_copy(self):
        await companion.run(self.args)
        self.args.action = "remove"
        for obj, attr, value in [(self.args, "sha256", "0" * 64), (self.args, "udid", "c" * 40)]:
            with patch.object(obj, attr, value), patch.object(self.usb, "udid", self.args.udid):
                with self.assertRaises(ValueError):
                    await companion.run(self.args)
        for edits in (dict(Path=PATH.replace("12345678-", "FFFFFFFF-")), dict(CFBundleVersion="37"),
                      dict(CFBundleIdentifier="local.dev.minstreltext"), dict(Path="/Applications/Other.app")):
            with patch.dict(self.installed, edits), self.assertRaises(ValueError):
                await companion.run(self.args)
        self.assertEqual(self.actions, ["Install"])
        self.assertEqual(self.receipt()["state"], "installed")

    @unittest.skipUnless(os.name == "posix", "POSIX receipt modes")
    async def test_public_receipt_rejected(self):
        await companion.run(self.args)
        self.args.action = "remove"
        self.args.receipt.chmod(0o644)
        with self.assertRaises(ValueError):
            await companion.run(self.args)
        self.assertEqual(self.actions, ["Install"])


if __name__ == "__main__":
    unittest.main()
