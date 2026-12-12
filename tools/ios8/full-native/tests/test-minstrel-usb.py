"""Offline transport tests. The pymobiledevice3 stack is replaced before enumeration."""
import hashlib
from io import BytesIO
from pathlib import Path
import plistlib
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import AsyncMock, patch
from zipfile import ZipFile

import minstrel_usb as usb


class Files:
    def __init__(self):
        self.data = {}
        self.dirs = {usb.DOCS}
        self.reads = []
        self.writes = []
        self.closed = False
        self.corrupt = False

    async def listdir(self, directory):
        return [Path(p).name for p in set(self.data) | self.dirs if str(Path(p).parent) == directory]

    async def stat(self, path):
        if path in self.dirs:
            return {"st_ifmt": "S_IFDIR"}
        return {"st_ifmt": "S_IFREG", "st_size": len(self.data[path])}

    async def fopen(self, path, mode):
        if mode == "w":
            self.data[path] = b""
        return [path, 0]

    async def fclose(self, handle):
        pass

    async def fwrite(self, handle, data, chunk_size):
        self.writes.append(chunk_size)
        self.data[handle[0]] = data + (b"!" if self.corrupt else b"")

    async def fread(self, handle, size):
        self.reads.append(size)
        data = self.data[handle[0]][handle[1]:handle[1] + size]
        handle[1] += len(data)
        return data

    async def rename(self, old, new):
        self.data[new] = self.data.pop(old)

    async def aclose(self):
        self.closed = True


class Proxy:
    def __init__(self, device):
        self.device = device

    async def __aenter__(self):
        return self

    async def __aexit__(self, *_):
        pass

    async def get_apps(self, application_type, bundle_identifiers):
        self.device.query = (application_type, bundle_identifiers)
        return self.device.apps

    async def install_from_bytes(self, data, cmd):
        self.device.installations.append((cmd, data))
        self.device.apps = {usb.BUNDLE: {"CFBundleShortVersionString": usb.VERSION,
                                         "CFBundleVersion": usb.BUILD}}


def mux(serial, wired=True):
    return SimpleNamespace(serial=serial, is_usb=wired, matches_udid=lambda s: s == serial)


def package(executable=bytes.fromhex("cefaedfe 0c000000 09000000 02000000"), **overrides):
    info = dict(CFBundleIdentifier=usb.BUNDLE, CFBundleShortVersionString=usb.VERSION,
                CFBundleVersion=usb.BUILD, CFBundlePackageType="APPL", CFBundleExecutable="NativeText",
                UIDeviceFamily=[2], MinimumOSVersion="6.1", UIFileSharingEnabled=True)
    info.update(overrides)
    buf = BytesIO()
    root = "Payload/NativeText.app/"
    with ZipFile(buf, "w") as archive:
        archive.writestr(root + "Info.plist", plistlib.dumps(info))
        archive.writestr(root + "NativeText", executable)
        for case in usb.R1:
            archive.writestr(root + "R1/Minstrel-R1-" + case + ".epub", b"test")
    return buf.getvalue()


def reader(extra=b"", identity="urn:minstrel:native-reader-fixture-v1"):
    buf = BytesIO()
    with ZipFile(buf, "w") as archive:
        archive.writestr("Book/package.opf", f"<identifier>{identity}</identifier>")
        archive.writestr("Book/reader.xhtml", extra)
    return buf.getvalue()


class TransportTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.files = Files()
        self.device = SimpleNamespace(udid="target-A", paired=True, close=AsyncMock(), apps={},
                                      installations=[], get_value=AsyncMock(side_effect=lambda key:
                                      {"ProductType": "iPad2,6", "ProductVersion": "6.1.3"}[key]))
        self.services = SimpleNamespace(devices=AsyncMock(return_value=[mux("target-A"), mux("wifi", False)]),
                                        open=AsyncMock(return_value=self.device), installer=Proxy,
                                        house=SimpleNamespace(create=AsyncMock(return_value=self.files)))
        replacing = patch.object(usb, "_stack", return_value=self.services)
        replacing.start()
        self.addCleanup(replacing.stop)
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.temp = Path(temp.name)

    async def test_usb_selection_and_redacted_info(self):
        self.services.devices.return_value.append(mux("target-B"))
        for serial in (None, "wifi", "absent"):
            with self.assertRaises(ValueError):
                async with usb.connect(serial):
                    self.fail("unexpected USB selection")
        self.services.open.assert_not_awaited()
        async with usb.connect("target-A") as link:
            self.services.open.assert_awaited_once_with(serial="target-A", connection_type="USB", autopair=False)
            self.assertEqual(await link.info(), {"model": "iPad2,6", "os": "6.1.3", "version": None, "build": None})
            self.assertEqual(self.device.query, ("User", [usb.BUNDLE]))
        self.device.close.assert_awaited_once()

    async def test_unpaired_wrong_identity_and_phone_are_refused(self):
        for paired, udid, model in [(False, "target-A", "iPad2,6"), (True, "wrong", "iPad2,6"),
                                    (True, "target-A", "iPhone4,1")]:
            self.device.paired, self.device.udid = paired, udid
            self.device.get_value = AsyncMock(side_effect=[model, "6.1.3"])
            with self.assertRaises(ValueError):
                async with usb.connect():
                    self.fail("unexpected target")
        self.assertEqual(self.device.close.await_count, 3)

    async def test_install_and_upgrade_only_compatible_validation_payload(self):
        path = self.temp / "candidate.ipa"
        async with usb.connect() as link:
            for overrides in [{"CFBundleIdentifier": "local.dev.minstreltext"}, {"MinimumOSVersion": "8.0"},
                              {"CFBundleVersion": "39"}, {"CFBundleShortVersionString": "0.38"},
                              {"UIDeviceFamily": [1]}, {"executable": b"other"}]:
                data = package(**overrides)
                path.write_bytes(data)
                with self.assertRaises(ValueError):
                    await link.install(path, hashlib.sha256(data).hexdigest())
            data = package()
            path.write_bytes(data)
            digest = hashlib.sha256(data).hexdigest()
            with self.assertRaises(ValueError):
                await link.install(path, "0" * 64)
            with self.assertRaises(ValueError):
                usb._verify_ipa(data, digest, "11.0")
            self.assertFalse(self.device.installations)
            self.assertEqual((await link.install(path, digest))["command"], "Install")
            upgrades = [("0.37", "37"), ("0.37.1", "38"), ("0.38", "39"), ("0.39", "40"), ("0.39.1", "41")]
            for version, build in upgrades:
                self.device.apps = {usb.BUNDLE: {"CFBundleShortVersionString": version, "CFBundleVersion": build}}
                result = await link.install(path, digest, self.temp)
                self.assertEqual(result["command"], "Upgrade")
                self.assertTrue(result["backup"])
                self.assertEqual((result["after"]["version"], result["after"]["build"]), ("0.39.1", "41"))
            for version, build in [("0.38", "40"), ("0.39", "39"), ("0.39", "500"), ("0.39", "41"), ("0.39.1", "40")]:
                self.device.apps = {usb.BUNDLE: {"CFBundleShortVersionString": version, "CFBundleVersion": build}}
                with self.assertRaises(ValueError):
                    await link.install(path, digest)
            self.assertEqual(self.device.installations, [("Install", data)] + [("Upgrade", data)] * len(upgrades))

    async def test_document_scope_request_publication_and_chunks(self):
        token = "minstrel-109a633d-fd71-4fdb-b820-a9485a05c5c6.tmp"
        async with usb.connect() as link:
            with self.assertRaises(FileNotFoundError):
                await link.read("minstrel-ready.json")
            for bad in ("..", "../outside", "dir/file", "file\\file", "x\x00y"):
                with self.assertRaises(ValueError):
                    await link.read(bad)
            with self.assertRaises(ValueError):
                await link.write("native-result.plist", b"{}")
            data = b'{"value":"' + b"x" * 17000 + b'"}'
            await link.write(token, data)
            await link.rename(token, usb.REQUEST)
            self.assertEqual(await link.read(usb.REQUEST), data)
            await link.write(token, b"{}")
            with self.assertRaises(ValueError):
                await link.rename(token, usb.REQUEST)
            with self.assertRaises(ValueError):
                await link.rename(usb.REQUEST, "native-result.plist")
            self.assertEqual(await link.read(usb.REQUEST), data)
            self.services.house.create.assert_awaited_once_with(
                lockdown=self.device, bundle_id=usb.BUNDLE, documents_only=True)
            self.assertEqual(max(self.files.reads), 8192)
            self.assertEqual(set(self.files.writes), {8192})
        self.assertTrue(self.files.closed)

    async def test_replacement_and_truncated_read_are_distinct(self):
        path = usb.DOCS + "/minstrel-ready.json"
        self.files.data[path] = b'{"busy":true}'
        original = self.files.fopen

        async def shorter(name, mode):
            self.files.data[name] = b"{}"
            return await original(name, mode)

        with patch.object(self.files, "fopen", shorter):
            with self.assertRaisesRegex(ValueError, "File changed during AFC read"):
                await usb._get(self.files, path)
        with patch.object(self.files, "fread", AsyncMock(return_value=b"")):
            with self.assertRaisesRegex(ValueError, "Incomplete AFC read"):
                await usb._get(self.files, path)

    async def test_fixture_preflight_rollback_copy_and_readback(self):
        path = self.temp / "Minstrel-reader-fixture.epub"
        path.write_bytes(reader())
        remote = "/Documents/" + path.name
        async with usb.connect() as link:
            other = self.temp / "Minstrel-personal.epub"
            other.write_bytes(reader())
            with self.assertRaises(ValueError):
                await link.push_fixtures([path, other])
            self.assertFalse(self.files.writes)
            self.assertEqual((await link.push_fixtures([path]))["written"], [path.name])
            self.assertEqual((await link.push_fixtures([path]))["unchanged"], [path.name])
            original = self.files.data[remote]
            path.write_bytes(reader(b"changed"))
            with self.assertRaises(ValueError):
                await link.push_fixtures([path])
            self.files.dirs.update(["/Documents/Reports", "/Documents/Reports/empty"])
            self.files.data["/Documents/Reports/a.plist"] = b"record"
            result = await link.push_fixtures([path], self.temp)
            backup = Path(result["backup"]["directory"])
            self.assertEqual((backup / path.name).read_bytes(), original)
            self.assertEqual((backup / "Reports/a.plist").read_bytes(), b"record")
            self.assertTrue((backup / "Reports/empty").is_dir())
            self.assertEqual(self.files.data[remote], path.read_bytes())
            self.files.data[remote] = reader(identity="different")
            with self.assertRaises(ValueError):
                await link.push_fixtures([path], self.temp)
            self.assertEqual(self.files.data[remote], reader(identity="different"))
            self.files.data[remote] = original
            self.files.corrupt = True
            with self.assertRaises(ValueError):
                await link.push_fixtures([path], self.temp)
            self.assertEqual(self.files.data[remote], original)

    async def test_backup_rejects_nonregular_files(self):
        self.files.data["/Documents/test"] = b"x"
        self.files.stat = AsyncMock(return_value={"st_ifmt": "S_IFLNK", "LinkTarget": "/outside"})
        async with usb.connect() as link:
            with self.assertRaises(ValueError):
                await link.backup(self.temp)
            self.assertFalse(self.files.reads)


if __name__ == "__main__":
    unittest.main()
