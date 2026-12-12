#!/usr/bin/env python3
"""Prepare synthetic fixtures for the isolated Minstrel device validator.

Run with an empty output directory. With no reuse flags this requires ffmpeg
(AAC, libmp3lame) and ffprobe on PATH. The optional 0.36 audio inputs are
verified against the synthetic release receipts. No source book is needed.

Copy only files listed in manifest.json's "documents" to the validation app.
R1/ is an optional manual corpus. The automated reliability gate embeds it.
Minstrel-reference-fixture.epub supplies synthetic timing and page geometry
for algorithm tests. Edition-specific assertions still need their original book.
This script does not read that edition, address a device or run the native tests.
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
from zipfile import ZIP_DEFLATED, ZIP_STORED, ZipFile, is_zipfile

HERE = Path(__file__).resolve().parent
BACKGROUND = "Minstrel-background-fallback-fixture.epub"
HANDOFF = "Minstrel-audiobook-handoff.epub"
READER = "Minstrel-reader-fixture.epub"
TIMED = "Minstrel-timed-plain-fixture.epub"
LIBRARY = "Minstrel-library-fixture.epub"
REFERENCE = "Minstrel-reference-fixture.epub"
# These are the only inputs reused from 0.36. In particular never reuse an
# older catalog or a reader companion made with another source of narration.
AUDIO = {
    "Minstrel-audiobook-mp3.mp3": "016a28b455298c07aa839861f7d09d42b9cf713f1319dc5c68da0cfd8d5581cc",
    "Minstrel-audiobook-m4b.m4b": "2df212f8008d382edd18abf7406d6484a9302e9ac7ae94d76c1862e6fcbee06f",
    "Minstrel-audiobook-abz.abz": "47c3c14218999205b12f081ee7f3edf75c5fe9f4d6b17444d38a7c0f7c3f1b10",
    HANDOFF: "b6978f96a00c341df7d969d2e93d4d78498c36b584289d8834d6595b2dd80beb",
}
FALLBACK_SHA = "623d03eb51a7f253fb3d75ed969b2444ea67cf97d44321cff95febb4efe831c6"
DOCUMENTS = {BACKGROUND, READER, TIMED, LIBRARY, REFERENCE, *AUDIO,
             "Minstrel-plain2-fixture.epub", "Minstrel-plain3-fixture.epub"}
for group, suffix, cases in (
        ("comic", "cbz", "bounds crc empty pages"),
        ("abz", "abz", "corrupt empty large-playlist natural playlist"),
        ("catalog", "epub", "a b bad changed crc none"),
        ("smil", "epub", "empty-end invalid-clock past-eof undeclared valid")):
    DOCUMENTS.update(f"Minstrel-{group}-{case}.{suffix}" for case in cases.split())

# Negative tests must fail at the intended member. Repacking these archives
# with a fresh CRC would silently remove the test.
BAD_CRC = {
    "Minstrel-abz-corrupt.abz": "Track2.wav",
    "Minstrel-comic-crc.cbz": "page1.png",
    "Minstrel-catalog-crc.epub": "Book/cover.png",
    "Minstrel-R1-late-crc.epub": "Book/last.xhtml",
}


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def reuse(source, dest, expected):
    if source.is_symlink() or not source.is_file() or source.stat().st_size > 1024 * 1024:
        raise SystemExit(f"Missing or unexpected synthetic seed: {source}")
    shutil.copyfile(source, dest)
    if sha(dest) != expected:
        raise SystemExit(f"Unrecognized synthetic seed: {source}")


def generate(name, *args):
    subprocess.run([sys.executable, "-B", HERE / f"make-{name}.py", *args],
                   stdout=subprocess.DEVNULL, check=True)


def fix_dates(path):
    """Pin generator timestamps in both copies of each ZIP entry."""
    # The offline sync validator independently verifies the entire timed
    # EPUB against its original edition, including DOS timestamps.
    stamp = ((12 << 11) | (42 << 5) | 21, (46 << 9) | (12 << 5) | 9) if path.name == TIMED else (0, 33)
    data = bytearray(path.read_bytes())
    with ZipFile(path) as archive:
        central = archive.start_dir
        for member in archive.infolist():
            local = member.header_offset
            if data[local:local+4] != b"PK\x03\x04" or data[central:central+4] != b"PK\x01\x02":
                raise ValueError(f"Unexpected fixture layout: {path.name}")
            for offset in (local + 10, central + 12):
                struct.pack_into("<HH", data, offset, *stamp)
            central += 46 + sum(struct.unpack_from("<HHH", data, central + 28))
    path.write_bytes(data)


def receipt(path):
    if path.name == "Minstrel-catalog-bad.epub":
        if is_zipfile(path) or path.read_bytes() != b"Not a ZIP archive":
            raise ValueError("Invalid catalog negative test")
    elif path.suffix in {".epub", ".cbz", ".abz"}:
        with ZipFile(path) as archive:
            if archive.testzip() != BAD_CRC.get(path.name):
                raise ValueError(f"Unexpected member checksum result: {path.name}")
            if path.suffix == ".epub" and archive.read("mimetype") != b"application/epub+zip":
                raise ValueError(f"Unexpected EPUB declaration: {path.name}")
    return {"name": path.name, "bytes": path.stat().st_size, "sha256": sha(path)}


def make_reference(root):
    """Produce a synthetic EPUB for timing, navigation and pagination tests."""
    with ZipFile(root / "Minstrel-catalog-a.epub") as catalog:
        cover = catalog.read("Book/cover.png")
    tone = (root / "Minstrel-audiobook-m4b.m4b").read_bytes()
    # The source contains 180 seconds of AAC. Keep the first three chapters
    # long enough for sleep, skip and background tests, with two successive
    # chapter handoffs. Distinct resource names exercise real decoder switches.
    seconds = 0
    words = ("Morning light falls across the empty platform.",
             "A local train waits near the river.",
             "Two bicycles lean against the station wall.",
             "The first ferry crosses the still water.",
             "We hear a whistle beyond the bridge.",
             "The driver checks the time before departure.",
             "A flock of birds circles the tower.",
             "The ticket office opens for the day.")
    pages, spine, navigation, durations = {}, [], [], []
    manifest = [
        '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>',
        '<item id="css" href="Styles/storyteller-readaloud.css" media-type="text/css"/>',
        '<item id="cover" href="cover.png" media-type="image/png" properties="cover-image"/>',
    ]
    for resource in range(1, 9):
        member = f"Audio/tone-{resource}.m4a"
        manifest.append(f'<item id="audio{resource}" href="{member}" media-type="audio/mp4"/>')
        pages[member] = tone
    for chapter in range(1, 146):
        name = f"chapter-{chapter}"
        timed = chapter <= 137
        title = f"Synthetic field notes {chapter}" if timed else f"Untimed appendix {chapter - 137}"
        overlay = f' media-overlay="mo{chapter}"' if timed else ""
        manifest.append(f'<item id="{name}" href="{name}.xhtml" media-type="application/xhtml+xml"{overlay}/>')
        spine.append(f'<itemref idref="{name}"/>')
        navigation.append(f'<li><a href="{name}.xhtml">{title}</a></li>')
        body = [f'<h1>{title}</h1>', '<p>Synthetic test book. The audio is a repeating tone.</p>']
        if timed:
            manifest.append(f'<item id="mo{chapter}" href="{name}.smil" media-type="application/smil+xml"/>')
            count, step = (48, 3) if chapter <= 3 else (12, 6)
            parts = []
            for index in range(count):
                # Chapter 1 needs a real third page for storage and reflow.
                # A line label stays outside the narrated sentence's span.
                label = f'<em>Observation {chapter}.{index + 1}</em><br/>'
                sentence = words[index % len(words)]
                if step == 6:
                    sentence += " " + words[(index + 1) % len(words)]
                fragment = f"note-{chapter}-{index + 1}"
                body.append(f'<p>{label}<span id="{fragment}">{sentence}</span></p>')
                resource = 1 + (chapter - 1) % 3
                begin = index * step
                # Exactly five within-chapter boundaries, each in a different
                # chapter. Switch to a distinct audio resource at source time 0.
                if 4 <= chapter <= 8 and index >= count // 2:
                    resource = chapter
                    begin -= count // 2 * step
                parts.append(f'<par><text src="{name}.xhtml#{fragment}"/>'
                             f'<audio src="Audio/tone-{resource}.m4a" clipBegin="{begin}s" '
                             f'clipEnd="{begin + step}s"/></par>')
            pages[f"{name}.smil"] = ('<smil xmlns="http://www.w3.org/ns/SMIL" version="3.0">'
                                     '<body><seq>' + "".join(parts) + '</seq></body></smil>')
            durations.append(f'<meta property="media:duration" refines="#mo{chapter}">{count * step}s</meta>')
            seconds += count * step
        else:
            body.extend(f"<p>{line}</p>" for line in words)
        pages[f"{name}.xhtml"] = (
            '<html xmlns="http://www.w3.org/1999/xhtml"><head>'
            f'<title>{title}</title><link rel="stylesheet" href="Styles/storyteller-readaloud.css" '
            'type="text/css"/></head><body>' + "".join(body) + '</body></html>')
    pages["nav.xhtml"] = ('<html xmlns="http://www.w3.org/1999/xhtml" '
                          'xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head>'
                          '<body><nav epub:type="toc"><ol>' + "".join(navigation) + '</ol></nav></body></html>')
    pages["package.opf"] = (
        '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        '<dc:identifier id="uid">urn:minstrel:synthetic-reference:1</dc:identifier>'
        '<dc:title>Minstrel Synthetic Reference</dc:title><dc:creator>Minstrel Tests</dc:creator>'
        '<dc:language>en</dc:language><meta property="dcterms:modified">2026-12-12T00:00:00Z</meta>'
        f'<meta property="media:duration">{seconds}s</meta>' + "".join(durations) +
        '</metadata><manifest>' + "".join(manifest) + '</manifest><spine>' + "".join(spine) +
        '</spine></package>')
    pages["cover.png"] = cover
    pages["Styles/storyteller-readaloud.css"] = "p { margin: 0 0 0.6em; } em { font-style: italic; }"
    with ZipFile(root / REFERENCE, "w", compression=ZIP_DEFLATED) as book:
        book.writestr("mimetype", "application/epub+zip", compress_type=ZIP_STORED)
        book.writestr("META-INF/container.xml",
                      '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">'
                      '<rootfiles><rootfile full-path="epub/package.opf" '
                      'media-type="application/oebps-package+xml"/></rootfiles></container>')
        for name, data in pages.items():
            book.writestr("epub/" + name, data)


def prepare(args, root):
    if args.reuse_audiobooks:
        for name, digest in AUDIO.items():
            reuse(args.reuse_audiobooks / name, root / name, digest)
    else:
        generate("audiobook-fixtures", "--output", root)
        (root / "Minstrel-audiobook-fixtures.json").unlink()
    background = root / BACKGROUND
    if args.reuse_fallback:
        reuse(args.reuse_fallback, background, FALLBACK_SHA)
    else:
        generate("background-fallback-fixture", background)
        fix_dates(background)
    generate("abz-fixtures", "--output", root)
    generate("comic-fixtures", root)
    generate("catalog-fixtures", root)
    generate("plain-fixtures", root)
    generate("smil-fixtures", root, "--audio-fixture", background)
    # The reader generator expects a particular ZIP member. Supply the short
    # 44.1 kHz synthetic tone for its 0.1–0.85 second clip.
    with ZipFile(background) as source:
        short = source.read("Book/audio/a-44100.m4a")
    with tempfile.TemporaryDirectory() as work:
        adapter = Path(work) / "tone.zip"
        with ZipFile(adapter, "w") as archive:
            archive.writestr("epub/Audio/000-opening.m4a", short)
        generate("reader-fixture", root / READER, "--source-epub", adapter)
    # Library clips extend to four seconds. Use the longer handoff tone.
    generate("library-fixture", root / HANDOFF, root / LIBRARY)
    with ZipFile(root / TIMED) as timed, ZipFile(root / LIBRARY) as library:
        if timed.read("Book/sample.m4a") != short or library.read("Book/sample.m4a") != (root / "Minstrel-audiobook-m4b.m4b").read_bytes():
            raise ValueError("Reader or library synthetic audio mismatch")

    make_reference(root)
    actual = {p.name for p in root.iterdir()}
    if actual != DOCUMENTS:
        raise ValueError(f"Unexpected Documents set: {sorted(actual ^ DOCUMENTS)}")
    for path in root.glob("*.epub"):
        if path.name not in (BACKGROUND, HANDOFF, "Minstrel-catalog-bad.epub"):
            fix_dates(path)
    if sha(root / TIMED) != "bd91e78b36f5bd81bbcb11ec6e6f716b52899a83bf1f9b157d4f25a5e97b1eb0":
        raise ValueError("Timed EPUB differs from the sync edition. Use the pinned --reuse-fallback input.")
    documents = [receipt(root / name) for name in sorted(DOCUMENTS)]
    r1 = root / "R1"
    generate("reliability-fixtures", r1)
    manual = [receipt(path) for path in sorted(r1.glob("*.epub"))]
    expected = json.loads((r1 / "expected.json").read_text())
    if len(manual) != 8 or any(item["sha256"] != expected[item["name"]]["sha256"] for item in manual):
        raise ValueError("Incomplete R1 corpus")
    manifest = {"synthetic": True, "documents": documents, "manualR1": manual,
                "referenceEditionIncluded": False}
    (root / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    return sum(record["bytes"] for record in documents)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("output", type=Path)
    parser.add_argument("--reuse-audiobooks", type=Path, help="directory with the four 0.36 synthetic audiobook files")
    parser.add_argument("--reuse-fallback", type=Path, help="0.36 synthetic mixed-rate fallback EPUB")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    if any(args.output.iterdir()):
        parser.error("Choose a new or empty output directory.")
    if not args.reuse_audiobooks and not shutil.which("ffprobe"):
        parser.error("Need ffprobe or --reuse-audiobooks.")
    if not (args.reuse_audiobooks and args.reuse_fallback) and not shutil.which("ffmpeg"):
        parser.error("Need ffmpeg or both --reuse flags.")
    with tempfile.TemporaryDirectory(dir=args.output.parent) as stage:
        total = prepare(args, Path(stage))
        for item in Path(stage).iterdir():
            item.rename(args.output / item.name)
    print(f"{len(DOCUMENTS)} Documents files, {total} bytes. Eight manual R1 EPUBs in R1/. See manifest.json.")


if __name__ == "__main__":
    main()
