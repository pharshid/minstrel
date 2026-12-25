"""Small, asynchronous, paired-USB-only transport for Minstrel Checks.

Requires pymobiledevice3 11.71.0 only on the host performing device operations.
One caller at a time. No pairing, launching, account access or uninstallation.
"""
import asyncio
from contextlib import asynccontextmanager
import hashlib
from io import BytesIO
import json
from pathlib import Path
import plistlib
import sys
import re
import tempfile
from types import SimpleNamespace
import uuid
from zipfile import ZipFile

BUNDLE = "local.dev.minstreltext.validation"
VERSION = "0.40"
BUILD = "42"
CHUNK = 8192
DOCS = "/Documents"
REQUEST = "minstrel-request.json"
MODE = "validation-mode.txt"
STAGED = re.compile(r"minstrel-[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\.tmp")
R1 = "dangling-id encryption late-crc multiple package-fxl single spine-fxl unequal".split()


def _check(condition, reason):
    if not condition:
        raise ValueError(reason)


def _sha(data):
    return hashlib.sha256(data).hexdigest()


def _component(name):
    _check(isinstance(name, str) and name not in ("", ".", "..")
           and not re.search(r"[/\\\x00-\x1f]", name), "Expected a single Documents name")
    return name


def _version(text):
    _check(isinstance(text, str) and re.fullmatch(r"[0-9]+(?:\.[0-9]+){1,2}", text),
           "Invalid iOS version")
    return tuple(int(n) for n in (text + ".0").split(".")[:3])


async def open_paired_usb(*, serial, connection_type, autopair):
    """Use only the selected, already trusted USB device, including on Windows."""
    _check(connection_type == "USB" and autopair is False and serial,
           "An existing USB pairing is required")
    from pymobiledevice3.lockdown import create_using_usbmux

    options = dict(serial=serial, connection_type="USB", autopair=False)
    device = await create_using_usbmux(**options)
    # Apple Mobile Device Service can retain a stale system pairing while the
    # iPad has already approved this Windows user. Ask the same client library
    # to validate that user's local pairing for this exact device. Do not
    # replace the system pairing or initiate pairing in a test command.
    if (sys.platform != "win32" or device.paired or
            not re.fullmatch(r"[a-fA-F0-9]{40}", serial) or
            (device.udid or "").lower() != serial.lower() or device.product_version != "6.1.3"):
        return device
    try:
        from pymobiledevice3.pair_records import create_pairing_records_cache_folder, get_local_pairing_record
        local = get_local_pairing_record(serial, create_pairing_records_cache_folder())
    except BaseException:
        await device.close()
        raise
    if not local:
        return device
    await device.close()
    return await create_using_usbmux(**options, pair_record=local)


def _stack():
    from pymobiledevice3.services.house_arrest import HouseArrestService
    from pymobiledevice3.services.installation_proxy import InstallationProxyService
    from pymobiledevice3.usbmux import list_devices

    class Installer(InstallationProxyService):
        # The default AFC write size stalls on the classic iPad. Override only
        # this instance's install upload, leaving the global AFC class intact.
        async def _upload_package(self, afc, remote_path, data, name):
            await _put(afc, remote_path, data)

    return SimpleNamespace(devices=list_devices, open=open_paired_usb,
                           house=HouseArrestService, installer=Installer)


@asynccontextmanager
async def connect(udid=None):
    services = _stack()
    matches = [d for d in await asyncio.wait_for(services.devices(), 10)
               if d.is_usb and (udid is None or d.matches_udid(udid))]
    _check(len(matches) == 1, "Select exactly one connected USB iPad with --udid")
    target = matches[0]
    device = await asyncio.wait_for(services.open(serial=target.serial, connection_type="USB",
                                                  autopair=False), 15)
    usb = USB(device, services)
    try:
        _check(device.paired and device.udid and target.matches_udid(device.udid),
               "The selected USB iPad must already be paired")
        usb.model = await device.get_value(key="ProductType")
        usb.os = await device.get_value(key="ProductVersion")
        _check(re.fullmatch(r"iPad\d+,\d+", usb.model or "") and _version(usb.os) >= (6, 1, 0),
               "Expected an iPad running iOS 6.1 or later")
        yield usb
    finally:
        try:
            await usb._close_files()
        finally:
            await device.close()


def _verify_ipa(data, digest, os_version):
    _check(isinstance(digest, str) and _sha(data) == digest.lower(), "IPA SHA-256 mismatch")
    root = "Payload/NativeText.app/"
    with ZipFile(BytesIO(data)) as archive:
        names = archive.namelist()
        _check(len(set(n.casefold() for n in names)) == len(names) and all(
            n.startswith(root) and ".." not in n.split("/") and "\\" not in n
            and ".app/" not in n[len(root):].lower() for n in names), "Unexpected IPA payload")
        _check(sum(z.file_size for z in archive.infolist()) <= 128 * 1024**2
               and not archive.testzip(), "Invalid validation IPA")
        info = plistlib.loads(archive.read(root + "Info.plist"))
        required = {"CFBundleIdentifier": BUNDLE, "CFBundleShortVersionString": VERSION,
                    "CFBundleVersion": BUILD, "CFBundlePackageType": "APPL",
                    "CFBundleExecutable": "NativeText", "UIDeviceFamily": [2],
                    "UIFileSharingEnabled": True}
        _check(all(info.get(k) == v for k, v in required.items())
               and _version(info.get("MinimumOSVersion")) <= _version(os_version) < (11, 0, 0),
               f"Expected a compatible Minstrel Checks {VERSION} build {BUILD} IPA")
        # The classic build is a thin 32-bit ARMv7 Mach-O executable. iOS 11
        # and later cannot run it. Installation services enforce code signing.
        with archive.open(root + "NativeText") as executable:
            _check(executable.read(16) == bytes.fromhex("cefaedfe 0c000000 09000000 02000000"),
                   "Expected the ARMv7 validation executable")
        _check(all(root + "R1/Minstrel-R1-" + case + ".epub" in names for case in R1),
               "Missing packaged R1 fixtures")


async def _put(afc, path, data):
    handle = await afc.fopen(path, "w")
    try:
        await afc.fwrite(handle, data, chunk_size=CHUNK)
    finally:
        await afc.fclose(handle)


async def _get(afc, path):
    attrs = await afc.stat(path)
    _check(attrs["st_ifmt"] == "S_IFREG" and "LinkTarget" not in attrs, "Expected a regular file")
    size = attrs["st_size"]
    result = bytearray()
    handle = await afc.fopen(path, "r")
    try:
        while len(result) < size:
            block = await afc.fread(handle, min(CHUNK, size - len(result)))
            # An atomic replacement between stat and open can shorten a
            # heartbeat. Check for replacement before reporting short data.
            if not block:
                break
            _check(len(block) <= size - len(result), "Incomplete AFC read")
            result.extend(block)
    finally:
        await afc.fclose(handle)
    end = await afc.stat(path)
    _check(all(attrs.get(field) == end.get(field) for field in ("st_ifmt", "st_size", "st_mtime")),
           "File changed during AFC read")
    _check(len(result) == size, "Incomplete AFC read")
    return bytes(result)


# Only named test-generator products qualify, including deliberate CRC failures.
_BOOKS = {"reader-fixture": "urn:minstrel:native-reader-fixture-v1",
          "timed-plain-fixture": "urn:minstrel:timed-plain-fixture-v1",
          "reference-fixture": "urn:minstrel:synthetic-reference:1",
          "library-fixture": "urn:minstrel:library-fixture",
          "background-fallback-fixture": "urn:minstrel:test:background-fallback-v1",
          "audiobook-handoff": "urn:minstrel:standalone-handoff-v1",
          "plain2-fixture": "urn:plain-test:2", "plain3-fixture": "urn:plain-test:3"}
for prefix, identity, cases in (
        ("catalog", "urn:catalog-test:", "a b changed none crc".split()),
        ("smil", "urn:minstrel:smil:", "valid empty-end past-eof undeclared invalid-clock".split()),
        ("R1", "urn:minstrel:r1:", R1)):
    _BOOKS.update({prefix + "-" + case: identity + case for case in cases})
_ARCHIVES = {
    "comic-pages.cbz": "Pages/page1.png Pages/page2.png Pages/page3.png Pages/page10.png "
                       "__MACOSX/._page0.png .hidden/page0.png ComicInfo.xml",
    "comic-bounds.cbz": "wide.png oversize.png", "comic-crc.cbz": "page1.png", "comic-empty.cbz": "notes.txt",
    "abz-playlist.abz": "lists/main.m3u8 Tracks/10.wav Tracks/2.wav Tracks/café.wav Tracks/unsupported.flac",
    "abz-natural.abz": "Track10.wav Track2.wav unsupported.flac",
    "abz-large-playlist.abz": "playlist.m3u8 track.wav", "abz-corrupt.abz": "Track2.wav",
    "abz-empty.abz": "empty.wav", "audiobook-abz.abz": "playlist.m3u8 Tracks/01.mp3 Tracks/02.m4b",
}


def _fixture(name, data):
    _check(name.startswith("Minstrel-") and data, "Expected a named Minstrel fixture")
    short = name[len("Minstrel-"):]
    if short == "catalog-bad.epub":
        valid = data == b"Not a ZIP archive"
    elif short in ("audiobook-mp3.mp3", "audiobook-m4b.m4b"):
        valid = b"Minstrel Native Tests" in data and b"Native Standalone" in data
    elif short == "audiobook-fixtures.json":
        meta = json.loads(data)
        valid = meta.get("synthetic") is True and meta.get("fixtureVersion") == 1
    elif short in _ARCHIVES:
        with ZipFile(BytesIO(data)) as archive:
            valid = sorted(archive.namelist()) == sorted(_ARCHIVES[short].split())
            # The two damaged CRC fixtures are intentional. Check their declared
            # member identity without trying to extract the corrupt member.
            members = {(z.CRC, z.file_size) for z in archive.infolist()}
            if short.startswith("abz-"):
                valid = valid and ((0, 0) if short == "abz-empty.abz" else (592767523, 3244)) in members
            elif short.startswith("comic-"):
                marker = {"comic-bounds.cbz": (1762153378, 12582913),
                          "comic-empty.cbz": (1763931061, 37)}.get(short, (3978467442, 217))
                valid = valid and marker in members
            else:
                valid = (valid and archive.getinfo("playlist.m3u8").file_size < 4096
                         and b"Synthetic MP3 track" in archive.read("playlist.m3u8"))
    elif short.endswith(".epub") and short[:-5] in _BOOKS:
        with ZipFile(BytesIO(data)) as archive:
            opf = archive.getinfo("epub/package.opf" if short == "reference-fixture.epub" else "Book/package.opf")
            identity = (">" + _BOOKS[short[:-5]] + "<").encode()
            valid = opf.file_size <= 1024**2 and identity in archive.read(opf)
    else:
        valid = False
    _check(valid, "Unrecognized validation fixture")


class USB:
    def __init__(self, device, services):
        self._device, self._services = device, services
        self.udid = device.udid
        self._files = None

    async def info(self):
        async with self._services.installer(self._device) as proxy:
            apps = await proxy.get_apps(application_type="User", bundle_identifiers=[BUNDLE])
        app = apps.get(BUNDLE, {})
        _check(BUNDLE not in apps or app.get("CFBundleShortVersionString"),
               "Could not identify installed validation app")
        return {"model": self.model, "os": self.os, "version": app.get("CFBundleShortVersionString"),
                "build": app.get("CFBundleVersion")}

    async def install(self, ipa, expected_sha256, backup_dir=None):
        data = Path(ipa).read_bytes()
        _verify_ipa(data, expected_sha256, self.os)
        before = await self.info()
        previous = (before["version"], before["build"])
        _check(previous in ((None, None), ("0.37", "37"), ("0.37.1", "38"), ("0.38", "39"), ("0.39", "40"), ("0.39.1", "41"), (VERSION, BUILD)),
               "Refusing to replace an unexpected validation build")
        command = "Upgrade" if before["version"] else "Install"
        saved = await self.backup(backup_dir) if backup_dir and before["version"] else None
        await self._close_files()
        async with self._services.installer(self._device) as proxy:
            await asyncio.wait_for(proxy.install_from_bytes(data, cmd=command), 120)
        after = await self.info()
        _check((after["version"], after["build"]) == (VERSION, BUILD),
               "Validation build not confirmed after installation")
        return {"before": before, "after": after, "sha256": _sha(data), "backup": saved,
                "command": command}

    async def _documents(self):
        if self._files is None:
            self._files = await self._services.house.create(
                lockdown=self._device, bundle_id=BUNDLE, documents_only=True)
        return self._files

    async def _close_files(self):
        if self._files is not None:
            files, self._files = self._files, None
            await files.aclose()

    async def listdir(self):
        return sorted(await (await self._documents()).listdir(DOCS))

    async def read(self, name):
        path = DOCS + "/" + _component(name)
        if name not in await self.listdir():
            raise FileNotFoundError(name)
        return await _get(await self._documents(), path)

    async def _stage(self, name, data):
        files = await self._documents()
        path = DOCS + "/" + _component(name)
        _check(name.casefold() not in {n.casefold() for n in await self.listdir()},
               "Staging file already exists")
        await _put(files, path, data)
        _check(await _get(files, path) == data, "AFC write did not verify")

    async def write(self, name, data):
        _check(isinstance(data, bytes) and 0 < len(data) <= 64 * 1024, "Invalid command size")
        if name == MODE:
            _check(len(data) < 64 and re.fullmatch(rb"[a-z0-9-]+", data.strip()), "Invalid launch mode")
            await self._publish(name, data)
            return
        _check(STAGED.fullmatch(name) and isinstance(json.loads(data), dict),
               "Only staged requests or validation mode may be written")
        await self._stage(name, data)

    async def rename(self, old, new):
        _check(STAGED.fullmatch(old) and new == REQUEST, "Unexpected request publication")
        names = await self.listdir()
        _check(old in names and new.casefold() not in {n.casefold() for n in names},
               "Missing staged request or another request is pending")
        files = await self._documents()
        content = await self.read(old)
        _check(len(content) <= 64 * 1024 and isinstance(json.loads(content), dict), "Invalid staged request")
        await files.rename(DOCS + "/" + old, DOCS + "/" + new)

    async def backup(self, backup_dir):
        """Take a fresh, private, read-only snapshot of this validation app's Documents."""
        root = Path(backup_dir)
        root.mkdir(parents=True, exist_ok=True)
        output = Path(tempfile.mkdtemp(prefix="minstrel-checks-", dir=root))
        files = await self._documents()
        hashes = {}

        async def copy(source, dest):
            for name in sorted(await files.listdir(source)):
                remote = source + "/" + _component(name)
                local = dest / name
                attrs = await files.stat(remote)
                if attrs["st_ifmt"] == "S_IFDIR" and "LinkTarget" not in attrs:
                    local.mkdir()
                    await copy(remote, local)
                else:
                    data = await _get(files, remote)
                    with local.open("xb") as stream:
                        stream.write(data)
                    digest = _sha(data)
                    _check(_sha(local.read_bytes()) == digest, "Host backup did not verify")
                    hashes[str(local.relative_to(output))] = digest

        await copy(DOCS, output)
        return {"directory": str(output), "files": hashes}

    async def _publish(self, name, data):
        staged = f"minstrel-{uuid.uuid4()}.tmp"
        await self._stage(staged, data)
        files = await self._documents()
        await files.rename(DOCS + "/" + staged, DOCS + "/" + name)
        _check(await self.read(name) == data, "Published file did not verify")

    async def push_fixtures(self, paths, backup_dir=None):
        """Preflight every input and collision before publishing any fixture."""
        pending, hashes, replaced = {}, {}, {}
        existing = {n.casefold(): n for n in await self.listdir()}
        for entry in paths:
            path = Path(entry)
            name = path.name
            _check(path.is_file() and not path.is_symlink() and name not in hashes,
                   "Expected a unique regular fixture file")
            data = path.read_bytes()
            _fixture(name, data)
            hashes[name] = _sha(data)
            if name.casefold() in existing:
                _check(existing[name.casefold()] == name, "Fixture filename collision")
                prior = await self.read(name)
                if data == prior:
                    continue
                _fixture(name, prior)
                _check(backup_dir, "Provide a host backup directory before replacing fixtures")
                replaced[name] = _sha(prior)
            pending[name] = data
        saved = await self.backup(backup_dir) if replaced else None
        for name, data in pending.items():
            current = {n.casefold(): n for n in await self.listdir()}
            if name in replaced:
                _check(saved["files"].get(name) == replaced[name] == _sha(await self.read(name)),
                       "Fixture changed after preflight")
            else:
                _check(name.casefold() not in current, "A file appeared after preflight")
            await self._publish(name, data)
        return {"files": hashes, "written": sorted(pending),
                "unchanged": sorted(hashes.keys() - pending.keys()), "backup": saved}
