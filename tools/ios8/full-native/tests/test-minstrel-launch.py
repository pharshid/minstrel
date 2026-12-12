#!/usr/bin/env python3
"""Offline launcher checks. No external processes or device access."""
import asyncio
import hashlib
from contextlib import asynccontextmanager, redirect_stdout
from io import StringIO
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import AsyncMock, Mock, patch

import minstrel_launch as launcher


UDID = "12abcdef" * 5
MODE = "--minstrel-remote"
BUNDLE = "local.dev.minstreltext.validation"


def result(stdout=b"", returncode=0):
    return subprocess.CompletedProcess([], returncode, stdout, b"")


def status(**fields):
    return result(plistlib.dumps(fields))


class LaunchTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name).resolve()
        self.log = self.directory / "run.log"
        suffix = ".exe" if os.name == "nt" else ""
        self.debugger = self.directory / ("idevicedebug" + suffix)
        self.mounter = self.directory / ("ideviceimagemounter" + suffix)
        for tool in (self.debugger, self.mounter):
            tool.touch()
            tool.chmod(0o700)
        self.image = self.directory / "8.4 (12H141)" / "DeveloperDiskImage.dmg"
        self.image.parent.mkdir()
        self.image.write_bytes(b"fixture")
        self.signature = self.image.with_suffix(".dmg.signature")
        self.signature.write_bytes(b"s" * 128)
        self.pair = dict(image=self.image, signature=self.signature)
        self.options = dict(udid=UDID, ios_version="6.1.3", args=[MODE],
                            log=self.log, tools_dir=self.directory)
        self.mount_options = dict(self.options, ios_version="8.4.1", **self.pair)
        run = patch.object(subprocess, "run", return_value=result())
        popen = patch.object(subprocess, "Popen")
        self.run_tool = run.start()
        self.start = popen.start()
        self.addCleanup(run.stop)
        self.addCleanup(popen.stop)

    def test_validate_is_local_only(self):
        for version, expected in (("6.1.3", "classic"), ("8.4.1", "dvt")):
            options = dict(self.options, ios_version=version)
            self.assertEqual(launcher.validate_request(**options), expected)
        self.assertEqual(launcher.validate_request(**self.mount_options), "dvt")
        self.assertFalse(self.log.exists())
        self.run_tool.assert_not_called()
        self.start.assert_not_called()

    def test_reject_invalid_launch_before_io(self):
        for edits in (
                dict(udid=None), dict(udid=""), dict(udid="g"*40),
                dict(ios_version="6.0"), dict(ios_version="8.5"), dict(ios_version="9.0"),
                dict(backend="dvt"), dict(backend="unknown"), dict(python_executable=""),
                dict(args=MODE), dict(args=[]), dict(args=[MODE, "--extra"]),
                dict(args=["local.dev.minstreltext"]), dict(args=["--verify-storyteller-reader-live"]),
                dict(image=self.image), dict(signature=self.signature),
                dict(image=self.image, signature=self.image), self.pair, dict(ios_version="8.4", backend="classic"),
                dict(log=self.image), dict(log=self.directory / "missing" / "new.log"),
                dict(backend="idevicedebug", tools_dir=self.directory / "missing")):
            with self.subTest(edits=edits), self.assertRaises(launcher.LaunchError):
                launcher.launch(**dict(self.options, **edits))
        self.assertEqual(self.image.read_bytes(), b"fixture")
        self.assertFalse(self.log.exists())
        self.run_tool.assert_not_called()
        self.start.assert_not_called()

    def test_debugger_logs_and_returns_without_waiting(self):
        child = Mock()

        def start(command, **streams):
            self.assertEqual(command, [str(self.debugger), "-u", UDID, "run", BUNDLE, MODE])
            self.assertEqual(streams["stderr"], subprocess.STDOUT)
            self.assertEqual(streams["stdin"], subprocess.DEVNULL)
            streams["stdout"].write(b"debug output")
            return child

        self.start.side_effect = start
        self.assertIs(launcher.launch(**self.options, backend="idevicedebug"), child)
        self.assertEqual(self.log.read_bytes(), b"debug output")
        self.assertEqual(self.run_tool.call_args.args[0][-4:], ["_check", UDID, "6.1.3", MODE])
        child.wait.assert_not_called()
        child.terminate.assert_not_called()
        with self.assertRaises(launcher.LaunchError):
            launcher.launch(**self.options)
        self.start.assert_called_once()

    def test_dvt_uses_explicit_python_without_libimobiledevice(self):
        self.debugger.unlink()
        self.mounter.unlink()
        launcher.launch(**dict(self.options, ios_version="8.4.1", python_executable=sys.executable))
        command = self.start.call_args.args[0]
        self.assertEqual(Path(command[0]), Path(sys.executable).absolute())
        self.assertEqual(command[-4:], ["_dvt", UDID, "8.4.1", MODE])

    def test_classic_uses_pinned_image_without_libimobiledevice(self):
        self.debugger.unlink()
        self.mounter.unlink()
        folder = self.directory / "6.1 (10B329)"
        self.image.parent.rename(folder)
        pair = [folder / p.name for p in (self.image, self.signature)]
        options = dict(self.options, image=pair[0], signature=pair[1])
        with self.assertRaises(launcher.LaunchError):
            launcher.launch(**options)
        self.run_tool.assert_not_called()
        hashes = tuple(hashlib.sha256(path.read_bytes()).hexdigest() for path in pair)
        with patch.object(launcher, "_LEGACY_DIGESTS", hashes):
            launcher.launch(**options)
        self.run_tool.assert_called_once()
        self.assertEqual(self.run_tool.call_args.args[0][-6:],
                         ["_check", UDID, "6.1.3", MODE, *map(str, pair)])
        self.assertEqual(self.start.call_args.args[0][-4:], ["_classic", UDID, "6.1.3", MODE])

    def test_mount_is_targeted_and_confirmed(self):
        self.run_tool.side_effect = [
            result(), status(ImagePresent=False), result(),
            status(ImageSignature=[self.signature.read_bytes()])]
        launcher.launch(**self.mount_options)
        query = [str(self.mounter), "-u", UDID, "-l", "-x"]
        mount = [str(self.mounter), "-u", UDID, str(self.image), str(self.signature)]
        calls = [call.args[0] for call in self.run_tool.call_args_list]
        self.assertEqual(calls[1:], [query, mount, query])
        self.start.assert_called_once()

    def test_matching_mounted_signature_skips_mount(self):
        self.run_tool.side_effect = [result(), status(ImageSignature=self.signature.read_bytes())]
        launcher.launch(**self.mount_options)
        self.assertEqual(self.run_tool.call_count, 2)
        self.start.assert_called_once()

    def test_abort_before_launch_on_usb_or_image_failure(self):
        for number, results in enumerate((
                [result(b"unpaired", 1)], [subprocess.TimeoutExpired("check", 30)],
                [result(), status(ImageSignature=[b"other"])],
                [result(), result(b"not a plist")], [result(), status(Error="DeviceLocked")],
                [result(), status(ImagePresent=False), result(b"invalid image", 1)],
                [result(), status(ImagePresent=False), result(), status(ImagePresent=False)])):
            self.run_tool.side_effect = results
            options = dict(self.mount_options, log=self.directory / f"attempt-{number}.log")
            with self.subTest(number=number), self.assertRaises(launcher.LaunchError):
                launcher.launch(**options)
            self.assertEqual(self.run_tool.call_count, len(results))
            self.run_tool.reset_mock()
        self.start.assert_not_called()


@asynccontextmanager
async def session(value):
    yield value


class WorkerTests(unittest.TestCase):
    def setUp(self):
        self.device = SimpleNamespace(udid=UDID, paired=True, product_type="iPad2,1", product_version="8.4.1")
        self.connect = AsyncMock(return_value=session(self.device))
        self.process = SimpleNamespace(launch=AsyncMock(return_value=123))
        self.provider = Mock(side_effect=session)
        modules = patch.dict(sys.modules, {
            "pymobiledevice3.lockdown": SimpleNamespace(create_using_usbmux=self.connect),
            "pymobiledevice3.services.dvt.instruments.dvt_provider": SimpleNamespace(DvtProvider=self.provider),
            "pymobiledevice3.services.dvt.instruments.process_control":
                SimpleNamespace(ProcessControl=lambda dvt: session(self.process)),
        })
        modules.start()
        self.addCleanup(modules.stop)

    def test_classic_uses_the_verified_connection(self):
        self.device.product_version = "6.1.3"
        checks = AsyncMock()
        with patch.dict(sys.modules, {"minstrel_classic": SimpleNamespace(launch_checks=checks)}):
            asyncio.run(launcher._usb("_classic", UDID, "6.1.3", MODE))
        self.connect.assert_awaited_once_with(serial=UDID, connection_type="USB", autopair=False)
        checks.assert_awaited_once_with(self.device, [MODE])
        self.provider.assert_not_called()

    def test_classic_queries_missing_product_type(self):
        self.device.product_type = None
        self.device.get_value = AsyncMock(return_value="iPad2,6")
        self.test_classic_uses_the_verified_connection()
        self.device.get_value.assert_awaited_once_with(key="ProductType")

    def test_dvt_only_our_app_on_paired_usb(self):
        log = StringIO()
        with redirect_stdout(log):
            asyncio.run(launcher._usb("_dvt", UDID, "8.4.1", MODE))
        self.connect.assert_awaited_once_with(serial=UDID, connection_type="USB", autopair=False)
        self.process.launch.assert_awaited_once_with(bundle_id=BUNDLE, arguments=[MODE], kill_existing=True)
        self.assertIn("123", log.getvalue())

    def test_mismatch_unpaired_and_invalid_mode_never_launch(self):
        for edits in (dict(udid="0"*40), dict(paired=False), dict(product_version="8.3"),
                      dict(product_type="iPhone5,1")):
            self.connect.return_value = session(SimpleNamespace(**dict(vars(self.device), **edits)))
            with self.subTest(edits=edits), self.assertRaises(launcher.LaunchError):
                asyncio.run(launcher._usb("_dvt", UDID, "8.4.1", MODE))
        with self.assertRaises(launcher.LaunchError):
            asyncio.run(launcher._usb("_dvt", UDID, "8.4.1", "another.bundle"))
        self.provider.assert_not_called()
        self.process.launch.assert_not_awaited()


class LegacyMountTests(unittest.TestCase):
    def setUp(self):
        class MissingService(Exception):
            pass

        self.path = "/PublicStaging/staging.dimage"
        self.device = AsyncMock()
        self.missing = MissingService()
        self.service = AsyncMock()
        self.device.start_lockdown_service.side_effect = [self.missing, self.service]
        self.afc = AsyncMock()
        self.afc.fopen.return_value = 7
        self.afc.exists.side_effect = [False, False, True]
        self.afc.stat.return_value = {"st_size": "5"}
        self.mounter = AsyncMock()
        modules = patch.dict(sys.modules, {
            "pymobiledevice3.exceptions": SimpleNamespace(InvalidServiceError=MissingService),
            "pymobiledevice3.services.afc": SimpleNamespace(AfcService=lambda device: session(self.afc)),
            "pymobiledevice3.services.mobile_image_mounter":
                SimpleNamespace(DeveloperDiskImageMounter=lambda device: session(self.mounter)),
        })
        modules.start()
        self.addCleanup(modules.stop)

    def mount(self):
        asyncio.run(launcher._mount_legacy(self.device, b"image", b"sig"))

    def test_existing_service_skips_staging(self):
        self.device.start_lockdown_service.side_effect = [self.service]
        self.mount()
        self.service.close.assert_awaited_once()
        self.afc.exists.assert_not_awaited()
        self.mounter.mount_image.assert_not_awaited()

    def test_existing_file_is_untouched(self):
        self.afc.exists.side_effect = [True, True]
        with self.assertRaises(launcher.LaunchError):
            self.mount()
        self.afc.fopen.assert_not_awaited()
        self.afc.rm_single.assert_not_awaited()
        self.mounter.mount_image.assert_not_awaited()

    def test_transfer_and_verify_service(self):
        self.mount()
        self.afc.makedirs.assert_awaited_once_with("/PublicStaging")
        self.afc.fopen.assert_awaited_once_with(self.path, "w")
        self.afc.fwrite.assert_awaited_once_with(7, b"image", chunk_size=8192)
        self.afc.fclose.assert_awaited_once_with(7)
        self.afc.rm_single.assert_awaited_once_with(self.path)
        self.mounter.mount_image.assert_awaited_once_with(
            "Developer", b"sig", {"ImagePath": "/private/var/mobile/Media" + self.path})
        self.device.start_lockdown_service.assert_awaited_with("com.apple.instruments.remoteserver")
        self.service.close.assert_awaited_once()
        self.mounter.lookup_image.assert_not_awaited()
        self.mounter.is_image_mounted.assert_not_awaited()

    def test_incomplete_upload_is_cleaned_without_mount(self):
        self.afc.stat.return_value = {"st_size": "4"}
        with self.assertRaises(launcher.LaunchError):
            self.mount()
        self.afc.rm_single.assert_awaited_once_with(self.path)
        self.mounter.mount_image.assert_not_awaited()

    def test_failed_write_closes_and_cleans(self):
        self.afc.fwrite.side_effect = OSError("disconnected")
        with self.assertRaises(OSError):
            self.mount()
        self.afc.fclose.assert_awaited_once_with(7)
        self.afc.rm_single.assert_awaited_once_with(self.path)
        self.mounter.mount_image.assert_not_awaited()

    def test_mount_is_not_success_until_service_available(self):
        self.device.start_lockdown_service.side_effect = [self.missing, self.missing]
        with self.assertRaises(launcher.LaunchError):
            self.mount()
        self.afc.rm_single.assert_awaited_once_with(self.path)


if __name__ == "__main__":
    unittest.main()
