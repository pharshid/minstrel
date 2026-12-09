#!/usr/bin/env python3
"""Generate original, deterministic CBZ fixtures; no downloaded media."""
import argparse
from pathlib import Path
import struct
import zlib
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED, ZIP_STORED

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("output", type=Path)
args = parser.parse_args()
args.output.mkdir(parents=True, exist_ok=True)

def png(width, height, rgb):
    def chunk(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data) & 0xffffffff)
    compressor = zlib.compressobj(6)
    row = b"\0" + bytes(rgb) * width
    pieces = [compressor.compress(row) for _ in range(height)]
    pieces.append(compressor.flush())
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", b"".join(pieces)) + chunk(b"IEND", b""))

def entry(name, compression=ZIP_DEFLATED):
    info = ZipInfo(name, (2000, 1, 1, 0, 0, 0))
    info.compress_type = compression
    info.external_attr = 0o100644 << 16
    return info

small = png(80, 120, (42, 110, 180))
with ZipFile(args.output / "Minstrel-comic-pages.cbz", "w") as archive:
    archive.writestr(entry("Pages/page10.png"), png(120, 80, (180, 90, 40)))
    archive.writestr(entry("Pages/page3.png"), b"This is deliberately not an image.")
    archive.writestr(entry("__MACOSX/._page0.png"), small)
    archive.writestr(entry("Pages/page2.png"), png(1536, 3072, (40, 160, 80)))
    archive.writestr(entry(".hidden/page0.png"), small)
    archive.writestr(entry("ComicInfo.xml"), "<ComicInfo><Title>Fixture</Title></ComicInfo>")
    archive.writestr(entry("Pages/page1.png"), small)

crc_path = args.output / "Minstrel-comic-crc.cbz"
with ZipFile(crc_path, "w") as archive:
    archive.writestr(entry("page1.png", ZIP_STORED), small)
blob = bytearray(crc_path.read_bytes())
name_size, extra_size = struct.unpack_from("<HH", blob, 26)
blob[30 + name_size + extra_size + len(small) // 2] ^= 1
crc_path.write_bytes(blob)

with ZipFile(args.output / "Minstrel-comic-bounds.cbz", "w") as archive:
    archive.writestr(entry("wide.png"), png(40000, 1, (100, 100, 100)))
    with archive.open(entry("oversize.png"), "w") as member:
        for _ in range(12 * 16):
            member.write(bytes(65536))
        member.write(b"x")

with ZipFile(args.output / "Minstrel-comic-empty.cbz", "w") as archive:
    archive.writestr(entry("notes.txt"), "A comic needs a supported image page.")
print("Created four CBZ fixtures in", args.output)
