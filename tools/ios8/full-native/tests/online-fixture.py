#!/usr/bin/env python3
"""Build a reproducible synthetic file or run the explicit paired Wi-Fi test."""
import argparse
import asyncio
import hashlib
import io
from pathlib import Path
import plistlib
import time
import zipfile

REFERENCE = "c4df41eab7987b2ce904d59a0dca1e057448047e7ce868193c544c80590bc99a"
EXPECTED = "4266e1d6156b801744bd877b2deb09b42d851db26308e9fc4cf145fe29c2cd27"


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
        archive.writestr(padding, bytes(24 * 1024 * 1024))
    if hashlib.sha256(output.getbuffer()).hexdigest() != EXPECTED:
        raise ValueError("Synthetic package did not match the device fixture")
    with destination.open("xb") as f:
        f.write(output.getbuffer())


async def measure(destination):
    from minstrel_usb import connect
    from minstrel_classic import launch_online_fixture
    name = "native-online-fixture.plist"
    async with connect() as device:
        if (device.model, device.os) != ("iPad2,6", "6.1.3"):
            raise ValueError("Expected the paired development iPad on iOS 6.1.3")
        old = await device.read(name) if name in await device.listdir() else None
        await device._close_files()
        await launch_online_fixture(device._device)
        end = time.monotonic() + 150
        while time.monotonic() < end:
            await asyncio.sleep(2)
            if name not in await device.listdir():
                continue
            data = await device.read(name)
            if old == data:
                continue
            result = plistlib.loads(data)
            with destination.open("xb") as f:
                f.write(data)
            if not result.get("ok"):
                raise RuntimeError("The live fixture did not pass. Inspect the private report.")
            for key in ("firstRenderSeconds", "primedRenderSeconds", "Mbps1", "Mbps2", "Mbps3"):
                print(key, round(result[key], 3))
            return
        raise TimeoutError("No fresh Wi-Fi fixture result")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    steps = parser.add_subparsers(dest="action", required=True)
    prepare = steps.add_parser("prepare")
    prepare.add_argument("reference", type=Path)
    prepare.add_argument("destination", type=Path)
    run = steps.add_parser("run")
    run.add_argument("destination", type=Path)
    args = parser.parse_args()
    if args.action == "prepare":
        make(args.reference, args.destination)
    else:
        asyncio.run(measure(args.destination))
