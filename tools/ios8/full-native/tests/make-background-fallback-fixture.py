#!/usr/bin/env python3
"""Generate the bounded native-reader mixed-rate fallback fixture.

Requires ffmpeg with its AAC encoder on PATH. Only Python's standard library
is otherwise used. The output is a self-contained EPUB 3 with one XHTML spine
section, 48 repeated 0..0.75 s clips from a stereo 44.1 kHz M4A, followed by
one 0..0.75 s clip from a stereo 48 kHz M4A. Total logical duration: 36.75 s.

Usage:
    python3 make-background-fallback-fixture.py OUTPUT.epub
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import wave
import zipfile

def write_wav(path, rate):
    with wave.open(str(path), "wb") as wav:
        wav.setnchannels(2)
        wav.setsampwidth(2)
        wav.setframerate(rate)
        # One second leaves room beyond the requested 0.75-second clip.
        frames = bytearray()
        for index in range(rate):
            t = index / rate
            left = round(2200 * math.sin(2 * math.pi * 311 * t))
            right = round(1800 * math.sin(2 * math.pi * 467 * t))
            frames.extend(struct.pack("<hh", left, right))
        wav.writeframes(frames)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        parser.error("ffmpeg with AAC encoding support is required on PATH")
    output = args.output.resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="minstrel-background-fallback-") as directory:
        temporary = Path(directory)
        audio = {}
        for label, rate in (("a-44100", 44100), ("b-48000", 48000)):
            wav = temporary / (label + ".wav")
            m4a = temporary / (label + ".m4a")
            write_wav(wav, rate)
            subprocess.run(
                [ffmpeg, "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
                 "-i", str(wav), "-map_metadata", "-1", "-c:a", "aac",
                 "-b:a", "64k", "-ar", str(rate), "-ac", "2",
                 "-movflags", "+faststart", str(m4a)],
                check=True,
            )
            audio[label] = m4a.read_bytes()

        paragraphs = []
        clips = []
        for index in range(1, 50):
            asset = "a-44100" if index <= 48 else "b-48000"
            sentence = (
                f"Scheduled 44.1 kilohertz clip {index} of 48."
                if index <= 48 else
                "Final 48 kilohertz clip using the compatibility playback backend."
            )
            paragraphs.append(f'<p id="cue-{index}">{sentence}</p>')
            clips.append(
                f'<par id="par-{index}"><text src="reader.xhtml#cue-{index}"/>'
                f'<audio src="audio/{asset}.m4a" clipBegin="0" clipEnd="0.75"/></par>'
            )
        container = """<?xml version="1.0" encoding="UTF-8"?>
<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
<rootfiles><rootfile full-path="Book/package.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>"""
        package = """<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="book-id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="book-id">urn:minstrel:test:background-fallback-v1</dc:identifier>
<dc:title>Native Background Fallback Fixture</dc:title>
<dc:creator>Minstrel Native Reader Tests</dc:creator><dc:language>en</dc:language>
<meta property="dcterms:modified">2026-12-08T00:00:00Z</meta>
<meta property="media:duration">0:00:36.750</meta>
<meta property="media:duration" refines="#readalong">0:00:36.750</meta>
</metadata>
<manifest>
<item id="reader" href="reader.xhtml" media-type="application/xhtml+xml" media-overlay="readalong"/>
<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
<item id="readalong" href="readalong.smil" media-type="application/smil+xml"/>
<item id="audio-a" href="audio/a-44100.m4a" media-type="audio/mp4"/>
<item id="audio-b" href="audio/b-48000.m4a" media-type="audio/mp4"/>
</manifest><spine><itemref idref="reader"/></spine>
</package>"""
        reader = (
            '<?xml version="1.0" encoding="UTF-8"?>'
            '<html xmlns="http://www.w3.org/1999/xhtml"><head>'
            '<title>Background compatibility handoff</title></head><body>'
            '<h1>Background compatibility handoff</h1>'
            + "".join(paragraphs) + "</body></html>"
        )
        navigation = """<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<head><title>Contents</title></head><body><nav epub:type="toc" id="toc">
<ol><li><a href="reader.xhtml">Background compatibility handoff</a></li></ol>
</nav></body></html>"""
        smil = (
            '<?xml version="1.0" encoding="UTF-8"?>'
            '<smil xmlns="http://www.w3.org/ns/SMIL" xmlns:epub="http://www.idpf.org/2007/ops" version="3.0">'
            '<body><seq epub:textref="reader.xhtml">'
            + "".join(clips) + "</seq></body></smil>"
        )
        members = {
            "META-INF/container.xml": container,
            "Book/package.opf": package,
            "Book/reader.xhtml": reader,
            "Book/nav.xhtml": navigation,
            "Book/readalong.smil": smil,
            "Book/audio/a-44100.m4a": audio["a-44100"],
            "Book/audio/b-48000.m4a": audio["b-48000"],
        }
        with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("mimetype", "application/epub+zip", compress_type=zipfile.ZIP_STORED)
            for name, value in members.items():
                archive.writestr(name, value)
    print(json.dumps({
        "output": str(output), "bytes": output.stat().st_size,
        "sha256": hashlib.sha256(output.read_bytes()).hexdigest(),
        "spineSections": 1, "cues": 49, "logicalSeconds": 36.75,
        "audio": [
            {"member": "Book/audio/a-44100.m4a", "sampleRate": 44100, "channels": 2, "repeatedClips": 48},
            {"member": "Book/audio/b-48000.m4a", "sampleRate": 48000, "channels": 2, "repeatedClips": 1},
        ],
    }, indent=2))

if __name__ == "__main__":
    main()
