# Milestone 0.10 — native library catalog

Target: iPad mini 1 (iPad2,6), ARMv7, iOS 8.4.1.
Baseline: ce2170d (0.9). This milestone addresses the first P1 roadmap item:
metadata, cached covers, sorting, recent activity, and independent progress.

## Architecture

- RBLocalLibrary discovers at most 500 regular EPUB files in Downloads and
  app Documents. Each row has a source fingerprint shared with RBTextAudit:
  device, inode, size and nanosecond mtime. The existing reading-position
  identity and the original Moby-Dick compatibility key are unchanged.
- RBLibraryCatalog uses a separate derived SQLite database at
  Library/Application Support/Minstrel/library-v1.sqlite. Metadata and a
  maximum 48 KiB JPEG thumbnail per source fingerprint persist across
  launches. A scan on the dedicated serial catalog queue reuses unchanged
  rows, reads added or changed sources, and prunes missing-file records.
  Pruning touches catalog records only, never the books or reading DB.
- The archive service's bounded dataForMember API validates the indexed
  member, declared size, CRC, exact decompressed length and source identity.
  It creates no extracted files. Catalog scans read container.xml (256 KiB
  maximum), OPF (4 MiB), an optional cover XHTML wrapper (256 KiB) and cover
  (8 MiB). The SVG renderer retains its own 2 MiB limit. No SMIL, chapter
  body or audio extraction is required for catalog discovery.
- Cover precedence is EPUB 3 cover-image, EPUB 2 cover metadata, then a
  local guide cover reference (including a simple image wrapper). The
  existing bounded native raster/static SVG renderer creates a fitted
  160 by 240 pixel thumbnail. Missing, unsupported or corrupt covers use
  explicit placeholders. Failed metadata is represented by a filename
  row rather than preventing other books from appearing.
- The native library screen has search, persistent Recent/Title/Author
  sorting, cover thumbnails, selected-book checkmark and two separate
  progress indicators. Recent uses the existing position-write timestamp.
  The position database is queried with indexed read-only lookups; its
  schema is unchanged. Library progress is a saved-position snapshot, not
  a continuously updating playback monitor.
- Reading progress is an explicitly labeled spine-section ordinal, not
  a percentage of text read. Listening progress uses elapsed and total
  source seconds from the already verified ordered media-overlay model.
  The derived small summary records the precise saved listening anchor,
  including resource, cue and offset; a stale summary is never used for
  exact time. Older/un-enriched positions use a labeled timed-section
  ordinal. Text-only books have no listening timeline. The summary is
  updated on a separate catalog worker when a committed audio anchor
  changes; normal reading writes with unchanged listening anchors do not
  repeat the summary calculation. No change to either playback backend.

## Validation on the physical iPad

Candidate reading-v10c: 36/36 isolated catalog checks passed. Test mode
uses scratch catalog/reading databases and copied synthetic fixtures,
not the ordinary database. Checks include EPUB 2/3 cover metadata,
the actual Standard Ebooks SVG cover of Moby-Dick, bounded reads, CRC
rejection, missing/unsafe member rejection, isolated corrupt archive,
missing-cover placeholder, metadata and thumbnail reuse after reopening
SQLite, file replacement, additions/removals, correct independent
position math, stale-summary rejection, sort/search, native cell image,
two bars and accessibility label. Temporary scratch files were removed.
All six uploaded fixtures were subsequently deleted from app Documents.

| Final isolated scan | Metadata scans | Cache hits | Bytes of members read | Time |
|---|---:|---:|---:|---:|
| Initial (5 sources) | 5 | 0 | 1,056,841 | 0.846 s |
| Unchanged, after SQLite reopen | 0 | 5 | 0 | 0.00626 s |
| One replacement, one addition, one removal | 2 | 3 | 2,009 | 0.0501 s |
| Unchanged again | 0 | 5 | 0 | 0.00554 s |

An earlier v10b run passed 35/35 checks (before scratch-cleanup assertion):
0.954 s cold, 0.00644 s warm, 0.0834 s changed.

Two independent ordinary-launch observations used the actual production
library loader, not the synthetic data source. Moby-Dick metadata and
publisher cover succeeded. The 1,235,991,820-byte EPUB needed only three
members (1,053,754 decompressed bytes) and no full extraction to populate
the catalog. The resulting JPEG is 18,248 bytes. First scan 0.8645 s,
second process launch 0.00705 s with zero member-read attempts. All
ordinary reading/listening fields were identical before and after the
upgrade and final launch (the legitimate updated timestamp can change).
The isolated test also left the ordinary SQLite bytes unchanged.

Final normal launch: 3.342 s ready, AVAudioEngine, structure/index/audio
cache hits, 106/106 first-chapter cue matches. The iPad is left paused
in the original book. Original book size unchanged; all four reader
apps remain installed. Available device storage: 5,257,273,344 bytes.

These are individual measurements on the device, not statistical
benchmark averages. Full-library scalability to 500 books, actual
touch gestures and live VoiceOver interaction are not verified. The
complete 0.9 playback and endurance suites were not repeated for this
catalog-only change; their evidence remains in the previous milestone.
The bounded metadata scanner is not an EPUB conformance validator.
Unsupported layout, SVG features and metadata refinements still have
limits. The local source fingerprint is not a cryptographic guarantee
against deliberate same-fingerprint content changes. An unchanged
malformed metadata row remains negatively cached until source identity
changes or the derived catalog is rebuilt.

## Reproduce

    python3 tools/ios8/full-native/build.py --build ~/tools/minstrel-ios8-build/audit/full-native/reading-v10c
    python3 tools/ios8/full-native/tests/make-catalog-fixtures.py BUILD_DIRECTORY

Copy the six Minstrel-catalog-*.epub fixtures into this app's Documents,
launch with --verify-native-catalog, and export native-catalog-result.
Remove the six named fixture EPUBs afterward. The flag
--observe-native-library opens the normal library on a normal launch
and records native-catalog-observation.plist; it does not start audio.
Two independent launches verify persistence. Ordinary launch has no flags.

The final ARMv7 package passed ZIP integrity, minimum iOS 8.0, background
audio declaration, and no direct Cordova/WebKit/JavaScriptCore linkage or
bundled JavaScript/HTML interface checks.

Verified IPA SHA256:
    18c258934b6824e9725859c44dcebed0485f5297940755238c64805baeb431db

Full reports, build logs and verified IPA on dev:
    ~/tools/minstrel-ios8-build/audit/full-native/reading-v10c/

Next P1 item: per-book appearance, margins, brightness, orientation lock
and fullscreen. Sleep timer, automatic rewind and broader EPUB fidelity
remain open, as do the physical P0 acceptance checks.
