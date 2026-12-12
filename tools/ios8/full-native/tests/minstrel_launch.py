"""USB launch helpers for Minstrel Checks 0.37.1.

The caller verifies the installed build and waits for a fresh report. Keep the
idevicedebug child alive while waiting. The Python launchers exit after the
launch. A successful child exit alone does not constitute a passing test.
"""
import asyncio
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
from xml.parsers.expat import ExpatError


BUNDLE = "local.dev.minstreltext.validation"
# The mailbox selects individual suites. Also support direct, single-mode
# launches of the same offline checks available from validation-mode.txt.
_MODES = {
    "--minstrel-remote", "--verify-native-reader-ui", "--verify-native-reliability",
    "--verify-native-catalog", "--verify-native-appearance", "--verify-native-speed",
    "--verify-native-smil", "--verify-native-p0", "--verify-native-listening",
}


class LaunchError(RuntimeError):
    """No suitable local tools, paired USB target or compatible developer image."""


def _target(udid, version, args, backend):
    if not isinstance(udid, str) or not re.fullmatch(r"[a-fA-F0-9]{40}", udid):
        raise LaunchError("Specify the 40-digit hexadecimal UDID of the paired USB device.")
    if not isinstance(version, str) or not re.fullmatch(
            r"6\.1(?:\.[1-6])?|8\.(?:0(?:\.[12])?|1(?:\.[123])?|[23]|4(?:\.1)?)", version):
        raise LaunchError("Expected the target's full iOS 6.1.x or iOS 8.x ProductVersion.")
    if (not isinstance(args, (tuple, list)) or len(args) != 1
            or not isinstance(args[0], str) or args[0] not in _MODES):
        raise LaunchError("Specify --minstrel-remote or one supported Minstrel Checks mode.")
    if version.startswith("6.") and backend in ("auto","classic") and args[0]!="--minstrel-remote":
        raise LaunchError("Use --minstrel-remote for iOS 6.1 and select an offline suite in the mailbox.")
    if backend == "auto":
        return "classic" if version.startswith("6.") else "dvt"
    if backend == "idevicedebug" or backend == ("classic" if version.startswith("6.") else "dvt"):
        return backend
    raise LaunchError("Select auto, classic (iOS 6), dvt (iOS 8), or idevicedebug.")


def _tool(name, tools_dir):
    if tools_dir is None:
        location = shutil.which(name)
    else:
        directory = Path(tools_dir).resolve()
        location = directory / (name + (".exe" if os.name == "nt" else ""))
    if not location or not Path(location).is_file() or not os.access(location, os.X_OK):
        raise LaunchError(f"Missing executable {name}. Supply the local libimobiledevice tools.")
    return str(Path(location).absolute())


def _image_pair(image, signature, version):
    if image is None and signature is None:
        return None
    if image is None or signature is None:
        raise LaunchError("Supply both the Apple developer image and its matching signature.")
    dmg, sig = Path(image).resolve(), Path(signature).resolve()
    if (dmg.name != "DeveloperDiskImage.dmg" or sig != dmg.with_suffix(".dmg.signature")
            or not dmg.is_file() or not 0 < dmg.stat().st_size <= 64 * 1024**2
            or not sig.is_file() or not 0 < sig.stat().st_size <= 4096):
        raise LaunchError("Expected a nonempty DeveloperDiskImage.dmg and adjacent .dmg.signature.")
    # Xcode DeviceSupport directories typically omit the patch release.
    # This checks the operator's version selection. iOS validates Apple's signature.
    label = re.fullmatch(r"(?:ddi-)?(\d+\.\d+(?:\.\d+)?)(?: \([A-Za-z0-9]+\))?", dmg.parent.name)
    major_minor = ".".join(version.split(".")[:2])
    if not label or label[1] not in (version, major_minor):
        raise LaunchError(f"Use an Apple DeviceSupport folder matching iOS {version}, e.g. 6.1 or 8.4 (12H141).")
    return dmg, sig


# Apple iOS 6.1 DeviceSupport pair verified on the classic iPad. No image
# is bundled, downloaded or modified by this launcher.
_LEGACY_DIGESTS = (
    "98a1f1f3b9d35c3695baa8335a1777e6ebd8b391060dd2f9e42ee9d07d2ffe04",
    "e9677836ca0a70bffc9921e41200e5f235f615d653e91c3952e4445faedeba86",
)


def _legacy_material(pair):
    data = tuple(path.read_bytes() for path in pair)
    if tuple(hashlib.sha256(blob).hexdigest() for blob in data) != _LEGACY_DIGESTS:
        raise LaunchError("The supplied files do not match the verified Apple 6.1 developer image pair.")
    return data


async def _instruments_available(device):
    # On 6.1 LookupImage returns no signature even after a successful mount.
    from pymobiledevice3.exceptions import InvalidServiceError
    try:
        service = await device.start_lockdown_service("com.apple.instruments.remoteserver")
    except InvalidServiceError:
        return False
    await service.close()
    return True


async def _mount_legacy(device, image, signature):
    from pymobiledevice3.services.afc import AfcService
    from pymobiledevice3.services.mobile_image_mounter import DeveloperDiskImageMounter
    if await _instruments_available(device):
        return
    path = "/PublicStaging/staging.dimage"
    async with DeveloperDiskImageMounter(device) as mounter, AfcService(device) as afc:
        if not await afc.exists("/PublicStaging"):
            await afc.makedirs("/PublicStaging")
        if await afc.exists(path):
            raise LaunchError("Existing staging.dimage left untouched. Cannot stage the developer image.")
        handle = await afc.fopen(path, "w")
        try:
            try:
                await afc.fwrite(handle, image, chunk_size=8192)
            finally:
                await afc.fclose(handle)
            if int((await afc.stat(path))["st_size"]) != len(image):
                raise LaunchError("Incomplete developer image transfer.")
            await mounter.mount_image("Developer", signature, {"ImagePath": "/private/var/mobile/Media" + path})
        finally:
            if await afc.exists(path):
                await afc.rm_single(path)
    if not await _instruments_available(device):
        raise LaunchError("Developer service unavailable after the image mount.")


def _prepare(udid, ios_version, args, log, *, backend="auto", tools_dir=None,
             image=None, signature=None, python_executable=sys.executable):
    selected = _target(udid, ios_version, args, backend)
    try:
        log_path = Path(log)
        if os.path.lexists(log_path) or not log_path.parent.is_dir():
            raise LaunchError("Select a new launch log in an existing directory.")
        interpreter = shutil.which(os.fspath(python_executable))
        if not interpreter:
            raise LaunchError("Supply a Python 3 executable with pymobiledevice3 installed.")
        worker = [str(Path(interpreter).absolute()), "-B", str(Path(__file__).resolve())]
        pair = _image_pair(image, signature, ios_version)
        check = worker + ["_check", udid, ios_version, *args]
        mounter = None
        if pair and ios_version.startswith("6."):
            _legacy_material(pair)
            check.extend(map(str, pair))
        elif pair:
            mounter = [_tool("ideviceimagemounter", tools_dir), "-u", udid]
        if selected == "idevicedebug":
            command = [_tool("idevicedebug", tools_dir), "-u", udid, "run", BUNDLE, *args]
        else:
            command = worker + ["_" + selected, udid, ios_version, *args]
        return selected, log_path, check, mounter, pair, command
    except (OSError, TypeError, ValueError) as error:
        raise LaunchError(f"Invalid local launch inputs: {error}") from error


def validate_request(udid, ios_version, args, log, **options):
    """Check local inputs only. No processes, device connections or file writes."""
    return _prepare(udid, ios_version, args, log, **options)[0]


def _run(command, operation, timeout=30):
    try:
        result = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired) as error:
        raise LaunchError(f"{operation} failed ({type(error).__name__}).") from error
    if result.returncode:
        detail = (result.stderr or result.stdout).decode("utf-8", "replace").strip()[-512:]
        raise LaunchError(f"{operation} failed ({result.returncode}): {detail}")
    return result.stdout


def _mounted(mounter, expected):
    raw = _run(mounter + ["-l", "-x"], "Developer image query")
    try:
        record = plistlib.loads(raw)
    except (ValueError, plistlib.InvalidFileException, ExpatError) as error:
        raise LaunchError("Unreadable developer image status.") from error
    if not isinstance(record, dict) or record.get("Error"):
        raise LaunchError("Device did not return developer image status.")
    signatures = record.get("ImageSignature")
    if signatures:
        if isinstance(signatures, bytes):
            signatures = [signatures]
        if not isinstance(signatures, list) or expected not in signatures:
            raise LaunchError("A different developer image is mounted. No replacement attempted.")
        return True
    if record.get("ImagePresent") is True:
        raise LaunchError("Mounted image supplied no signature for comparison. Check the image before retrying.")
    return False


def launch(udid, ios_version, args, log, **options):
    """Return a live Popen handle. A failed launch may leave a diagnostic log."""
    _, path, check, mounter, pair, command = _prepare(udid, ios_version, args, log, **options)
    try:
        with path.open("xb") as output:
            _run(check, "Paired USB target and image check", timeout=120 if pair else 30)
            if mounter:
                dmg, signature = pair
                expected = signature.read_bytes()
                if not _mounted(mounter, expected):
                    _run(mounter + [str(dmg), str(signature)], "Apple developer image mount", timeout=120)
                    if not _mounted(mounter, expected):
                        raise LaunchError("iOS did not confirm the developer image mount.")
            return subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=output,
                                    stderr=subprocess.STDOUT, start_new_session=(os.name != "nt"))
    except OSError as error:
        raise LaunchError(f"Cannot start Minstrel Checks: {error}") from error


async def _usb(operation, udid, version, mode, *files):
    """Use the host's configured pymobiledevice3 interpreter, never automatic pairing."""
    if operation not in ("_check", "_classic", "_dvt"):
        raise LaunchError("Invalid launch helper operation.")
    _target(udid, version, [mode], "auto" if operation == "_check" else operation[1:])
    material = None
    if files:
        if operation != "_check" or not version.startswith("6.") or len(files) != 2:
            raise LaunchError("Unexpected launch helper arguments.")
        material = _legacy_material(_image_pair(*files, version))
    from pymobiledevice3.lockdown import create_using_usbmux
    async with await create_using_usbmux(serial=udid, connection_type="USB", autopair=False) as device:
        if not device.paired or (device.udid or "").lower() != udid.lower():
            raise LaunchError("Specified device is not paired over USB. No pairing attempted.")
        model = device.product_type or await device.get_value(key="ProductType")
        if not re.fullmatch(r"iPad\d+,\d+", model or ""):
            raise LaunchError("Expected an iPad on the specified USB connection.")
        if device.product_version != version:
            raise LaunchError(f"Expected iOS {version}, found {device.product_version}.")
        if material:
            await _mount_legacy(device, *material)
        if operation == "_classic":
            from minstrel_classic import launch_checks
            await launch_checks(device, [mode])
        elif operation == "_dvt":
            from pymobiledevice3.services.dvt.instruments.dvt_provider import DvtProvider
            from pymobiledevice3.services.dvt.instruments.process_control import ProcessControl
            async with DvtProvider(device) as dvt, ProcessControl(dvt) as process:
                pid = await process.launch(bundle_id=BUNDLE, arguments=[mode], kill_existing=True)
                if not isinstance(pid, int) or pid <= 0:
                    raise LaunchError("DVT did not return a valid process ID.")
                print(f"Minstrel Checks PID {pid}")


if __name__ == "__main__":
    try:
        asyncio.run(asyncio.wait_for(_usb(*sys.argv[1:]), timeout=90))
    except Exception as error:
        print(f"{type(error).__name__}: {error}", file=sys.stderr)
        sys.exit(1)
