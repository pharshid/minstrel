#!/usr/bin/env python3
"""Generate bounded synthetic MP3, chaptered M4B and ABZ playback fixtures.

Requires existing ffmpeg (AAC and libmp3lame) and ffprobe executables. No private
media, network, device access or system package installation is used. Each track
is 180 seconds by default so the native validator can exercise a genuine
60-second background interval after foreground lifecycle checks. The low-volume
synthetic tone is not a transcript or a narration-quality test.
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


def run(command):
    return subprocess.check_output(command, stderr=subprocess.STDOUT, text=True)


def probe(path, ffprobe):
    return json.loads(run([ffprobe, "-v", "error", "-show_format", "-show_streams",
                           "-show_chapters", "-of", "json", str(path)]))


def write_handoff(output, audio):
    """A 90-second synchronized sentence leaves time for ownership transitions."""
    path = output / "Minstrel-audiobook-handoff.epub"
    container = '<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles><rootfile full-path="Book/package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'
    package = '''<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">urn:minstrel:standalone-handoff-v1</dc:identifier><dc:title>Native Audiobook Handoff Fixture</dc:title><dc:language>en</dc:language><meta property="dcterms:modified">2026-12-10T00:00:00Z</meta><meta property="media:duration">0:01:30.000</meta><meta property="media:duration" refines="#overlay">0:01:30.000</meta></metadata>
<manifest><item id="reader" href="reader.xhtml" media-type="application/xhtml+xml" media-overlay="overlay"/><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/><item id="overlay" href="reader.smil" media-type="application/smil+xml"/><item id="audio" href="audio.m4a" media-type="audio/mp4"/></manifest><spine><itemref idref="reader"/></spine></package>'''
    reader = '<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>Audiobook handoff</title></head><body><h1>Audiobook handoff</h1><p id="spoken">This synthetic synchronized sentence holds one stable reading anchor while playback ownership changes between the ebook reader and the standalone audiobook.</p></body></html>'
    nav = '<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body><nav epub:type="toc"><ol><li><a href="reader.xhtml">Audiobook handoff</a></li></ol></nav></body></html>'
    smil = '<?xml version="1.0"?><smil xmlns="http://www.w3.org/ns/SMIL" version="3.0"><body><seq><par><text src="reader.xhtml#spoken"/><audio src="audio.m4a" clipBegin="0s" clipEnd="90s"/></par></seq></body></smil>'
    entries = [("mimetype", b"application/epub+zip"), ("META-INF/container.xml", container.encode()),
               ("Book/package.opf", package.encode()), ("Book/reader.xhtml", reader.encode()),
               ("Book/nav.xhtml", nav.encode()), ("Book/reader.smil", smil.encode()), ("Book/audio.m4a", audio)]
    with zipfile.ZipFile(path, "w") as archive:
        for name, content in entries:
            item = zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0))
            item.create_system = 3
            item.external_attr = 0o100644 << 16
            item.compress_type = zipfile.ZIP_STORED if name == "mimetype" else zipfile.ZIP_DEFLATED
            archive.writestr(item, content)
    with zipfile.ZipFile(path) as archive:
        assert archive.testzip() is None
    return path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--ffprobe", default="ffprobe")
    parser.add_argument("--seconds", type=int, default=180, choices=range(150, 301))
    args = parser.parse_args()
    ffmpeg, ffprobe = shutil.which(args.ffmpeg), shutil.which(args.ffprobe)
    if not ffmpeg or not ffprobe:
        parser.error("Existing ffmpeg and ffprobe executables are required; use --ffmpeg/--ffprobe for local paths")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    names = {"mp3": "Minstrel-audiobook-mp3.mp3",
             "m4b": "Minstrel-audiobook-m4b.m4b",
             "abz": "Minstrel-audiobook-abz.abz"}
    # Refuse to replace an earlier fixture set accidentally; use a fresh output.
    if any((output / name).exists() for name in names.values()):
        parser.error("Output already contains audiobook fixtures; choose a fresh directory")
    with tempfile.TemporaryDirectory(prefix="minstrel-audiobook-fixtures-") as temp:
        work = Path(temp)
        wav = work / "synthetic-tone.wav"
        sample_rate = 22050
        # A 64-sample period keeps the codec fixture compact without substituting
        # silence; every decoded second still contains a real 344.5 Hz tone.
        period = b"".join(struct.pack("<h", round(380 * math.sin(2 * math.pi * i / 64)))
                           for i in range(64))
        frames = sample_rate * args.seconds
        with wave.open(str(wav), "wb") as audio:
            audio.setparams((1, 2, sample_rate, 0, "NONE", "not compressed"))
            audio.writeframesraw((period * ((frames + 63) // 64))[:frames * 2])
        metadata = work / "chapters.txt"
        thirds = [0, args.seconds // 3, 2 * args.seconds // 3, args.seconds]
        metadata.write_text(";FFMETADATA1\ntitle=Native Standalone M4B Fixture\nartist=Minstrel Native Tests\n" +
                            "".join("[CHAPTER]\nTIMEBASE=1/1000\nSTART=%d\nEND=%d\ntitle=Synthetic chapter %d\n" %
                                    (thirds[i] * 1000, thirds[i + 1] * 1000, i + 1) for i in range(3)), encoding="utf-8")
        common = [ffmpeg, "-nostdin", "-hide_banner", "-loglevel", "error", "-y", "-i", str(wav)]
        run(common + ["-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact",
                      "-c:a", "libmp3lame", "-b:a", "32k", "-ar", str(sample_rate), "-ac", "1",
                      "-write_xing", "0", "-id3v2_version", "3", "-metadata", "title=Native Standalone MP3 Fixture",
                      "-metadata", "artist=Minstrel Native Tests", str(output / names["mp3"])])
        run(common + ["-i", str(metadata), "-map", "0:a", "-map_metadata", "1", "-map_chapters", "1",
                      "-fflags", "+bitexact", "-flags:a", "+bitexact", "-c:a", "aac", "-b:a", "32k",
                      "-ar", str(sample_rate), "-ac", "1", "-movflags", "+faststart", "-f", "ipod",
                      str(output / names["m4b"])])
    records = {}
    for kind in ("mp3", "m4b"):
        path = output / names[kind]
        info = probe(path, ffprobe)
        streams = [s for s in info["streams"] if s.get("codec_type") == "audio"]
        assert len(streams) == 1 and streams[0]["codec_name"] == ("mp3" if kind == "mp3" else "aac")
        duration = float(info["format"]["duration"])
        assert abs(duration - args.seconds) < 0.3, (kind, duration)
        if kind == "m4b":
            assert len(info["chapters"]) == 3
        records[kind] = {"name": path.name, "bytes": path.stat().st_size,
                         "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
                         "codec": streams[0]["codec_name"], "sampleRate": int(streams[0]["sample_rate"]),
                         "channels": streams[0]["channels"], "durationSeconds": duration,
                         "chapters": len(info.get("chapters", []))}
    playlist = ("#EXTM3U\n#EXTINF:%d,Synthetic MP3 track\nTracks/01.mp3\n"
                "#EXTINF:%d,Synthetic M4B track\nTracks/02.m4b\n" % (args.seconds, args.seconds)).encode()
    with zipfile.ZipFile(output / names["abz"], "w") as archive:
        for member, content in [("playlist.m3u8", playlist),
                                ("Tracks/01.mp3", (output / names["mp3"]).read_bytes()),
                                ("Tracks/02.m4b", (output / names["m4b"]).read_bytes())]:
            item = zipfile.ZipInfo(member, (1980, 1, 1, 0, 0, 0))
            item.create_system = 3
            item.external_attr = 0o100644 << 16
            item.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(item, content)
    path = output / names["abz"]
    with zipfile.ZipFile(path) as archive:
        assert archive.testzip() is None
        assert archive.namelist() == ["playlist.m3u8", "Tracks/01.mp3", "Tracks/02.m4b"]
        assert hashlib.sha256(archive.read("Tracks/01.mp3")).hexdigest() == records["mp3"]["sha256"]
        assert hashlib.sha256(archive.read("Tracks/02.m4b")).hexdigest() == records["m4b"]["sha256"]
    records["abz"] = {"name": path.name, "bytes": path.stat().st_size,
                      "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
                      "tracks": ["Tracks/01.mp3", "Tracks/02.m4b"]}
    path = write_handoff(output, (output / names["m4b"]).read_bytes())
    records["handoff"] = {"name": path.name, "bytes": path.stat().st_size,
                          "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
                          "narrationSeconds": 90}
    manifest = {"fixtureVersion": 1, "synthetic": True, "durationSeconds": args.seconds,
                "defaultBackgroundSeconds": 60, "ffmpeg": run([ffmpeg, "-version"]).splitlines()[0],
                "fixtures": records}
    (output / "Minstrel-audiobook-fixtures.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(json.dumps(manifest, indent=2))


if __name__ == "__main__":
    main()
