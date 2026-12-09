#!/usr/bin/env python3
"""Generate small, deterministic ABZ fixtures for native archive validation."""
import argparse
import io
import math
from pathlib import Path
import struct
import wave
import zipfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--output", type=Path, required=True)
args = parser.parse_args()
args.output.mkdir(parents=True, exist_ok=True)
buffer = io.BytesIO()
with wave.open(buffer, "wb") as audio:
    audio.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
    audio.writeframes(b"".join(struct.pack("<h", int(1000 * math.sin(i * 2 * math.pi * 440 / 8000))) for i in range(1600)))
tone = buffer.getvalue()

def archive(name, entries, compression=zipfile.ZIP_DEFLATED):
    path = args.output / name
    with zipfile.ZipFile(path, "w") as output:
        for member, content in entries:
            info = zipfile.ZipInfo(member, (1980, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            info.compress_type = compression
            output.writestr(info, content)
    return path

playlist = ("#EXTM3U\n#EXTINF:0.2,First 😀\n../Tracks/10.wav\n../Tracks/2.wav\n"
            "../Tracks/café.wav\n../Tracks/not-here.mp3\n../Tracks/unsupported.flac\n"
            "https://example.invalid/audio.mp3\n../../outside.mp3\n").encode("utf-8")
archive("Minstrel-abz-playlist.abz", [("lists/main.m3u8", playlist), ("Tracks/10.wav", tone),
        ("Tracks/2.wav", tone), ("Tracks/café.wav", tone), ("Tracks/unsupported.flac", b"unsupported fixture")])
archive("Minstrel-abz-natural.abz", [("Track10.wav", tone), ("Track2.wav", tone), ("unsupported.flac", b"unsupported fixture")])
archive("Minstrel-abz-large-playlist.abz", [("playlist.m3u8", b"#" + b" " * (256 * 1024)), ("track.wav", tone)])
archive("Minstrel-abz-empty.abz", [("empty.wav", b"")])
corrupt = archive("Minstrel-abz-corrupt.abz", [("Track2.wav", tone)], zipfile.ZIP_STORED)
with zipfile.ZipFile(corrupt) as source:
    member = source.getinfo("Track2.wav")
with corrupt.open("r+b") as output:
    output.seek(member.header_offset)
    header = output.read(30)
    name_bytes, extra_bytes = struct.unpack_from("<HH", header, 26)
    offset = member.header_offset + 30 + name_bytes + extra_bytes + len(tone) - 1
    output.seek(offset)
    old = output.read(1)
    output.seek(offset)
    output.write(bytes([old[0] ^ 1]))
with zipfile.ZipFile(corrupt) as source:
    assert source.testzip() == "Track2.wav"
for path in sorted(args.output.glob("Minstrel-abz-*.abz")):
    print(f"{path.name}: {path.stat().st_size} bytes")
