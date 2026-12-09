# Milestone 0.13 — SMIL timing compatibility candidate

**Historical candidate report.** The cumulative 0.13 build has since been
installed and validated. See [device acceptance and identity correction](MILESTONE-0.13-DEVICE.md)
for current status.

Baseline: 544b640 (0.12). Target: iPad mini 1, iOS 8.4.1.
This is a host-validated build candidate, not an installed or accepted
device release. The installed 0.11 application remains unchanged.

## Implementation

- RBSMILTiming.h provides bounded, locale-independent clock parsing for
  full and partial clocks, timecounts and h/min/s/ms units. Signed values,
  exponents, malformed fractions, out-of-range minute/second fields,
  nonfinite values and unsupported timing expressions are rejected.
- RBSMILTree.h visits namespace-correct nested seq/par elements in
  document order, with a 64-level sequence nesting limit and an overall
  100,000-cue publication budget. Each supported par has one text and one
  audio child. A missing clipBegin defaults to zero. A missing clipEnd
  remains distinct from an explicitly invalid clock.
- For sources needing a duration, RBTextAudit performs one bounded
  local archive extraction per distinct member, using AVAudioFile frame
  length/rate or the compatibility AVAudioPlayer duration. It does not
  activate an audio session. It clamps explicit ends for those same
  probed resources and rejects empty or backward resolved intervals.
  Duration extraction has a 64 MiB per-member limit, 512 MiB cumulative
  limit and 256-resource limit. The disposable probe directory is
  separate from playback slots and is removed after probing; interrupted
  probe directories are cleaned on preparation. Explicit-only sources
  retain existing playback-time duration validation without an extra
  indexing-time extraction.
- Audio paths must resolve locally, exist in the archive and be declared
  by the OPF manifest. Supported audio extensions remain M4A and MP3.
  The publication index format advances to 4, invalidating older index
  receipts without changing publication identity or the ordinary
  reading-position schema. A warm format-4 index needs no duration
  probes.
- Existing limitations remain: local XHTML fragment targets, one audio
  plus text child per par, no TTS, no embedded media playback, no shared
  media-overlay documents, no arbitrary fixed-layout support. This
  is not general EPUB/SMIL conformance.

## Host results

All 81 portable timing/tree assertions passed under the normal compiler,
undefined-behavior sanitizer and 64-bit long-double mode. The production
walker was run on all 137 original Moby-Dick SMIL documents and compared
with the prior device-exported format-3 index. All 10,181 ordered cue
references and roles and all 20,362 clock values matched exactly under
the host's extended-precision arithmetic. With 64-bit long-double
arithmetic 130 values differed by at most 1.7763568394002505e-15 seconds;
no rounded sample-frame indices changed at 44.1 or 48 kHz. This models
numeric precision, not execution on an ARM device. Independent verification
of the prior index also passed all 293 structure digests and complete
145-section spine. The new format-4 index itself has not yet been
exported from the iPad.

Five generated fixtures reuse the earlier synthetic mixed-rate AAC
tones. The portable walker accepted valid, past-eof and undeclared
fixtures structurally, and rejected empty-end and invalid-clock as
expected. Decoder duration resolution and OPF membership rejection of
past-eof/undeclared require the compiled native fixture suite and have
not yet run. The native suite also checks probe accounting, cleanup,
native text mapping and a warm index reopening with zero probes.

The final build compiled 125 native sources. Package ZIP integrity,
ARMv7, iOS 8.0 minimum deployment, background-audio declaration and
absence of bundled JavaScript/HTML interface and direct WebKit/Cordova/
JavaScriptCore linkage all passed.

## Reproduce

From the repository root:

    cc -std=c99 -O2 -Wall -Wextra -Werror $(pkg-config --cflags libxml-2.0) tools/ios8/full-native/tests/test-smil.c $(pkg-config --libs libxml-2.0) -lm -o /tmp/minstrel-test-smil
    /tmp/minstrel-test-smil
    python3 tools/ios8/full-native/tests/compare-smil-index.py ORIGINAL.epub EXPORTED_INDEX.plist /tmp/minstrel-test-smil
    python3 tools/ios8/full-native/build.py --build ~/tools/minstrel-ios8-build/audit/full-native/smil-v13-final

Generate the five synthetic EPUBs with tests/make-smil-fixtures.py
BUILD_DIRECTORY --audio-fixture PREVIOUS_BACKGROUND_FALLBACK_FIXTURE.epub.
When device access is restored, upload only those named test EPUBs,
launch with --verify-native-smil, and export native-smil-result.plist.
The validation does not open the ordinary position database or start
audio. Remove the named fixtures after testing.

## Deployment gate

Following USB reconnection, the iPad reported the correct model,
1,235,991,820-byte original book and 5,279,809,536 bytes free. The
developer DTX capability handshake still timed out. No app installation
or removal, ordinary position writes, or book modifications occurred.

Pending: normal iPad restart/unlock and reconnection; 0.11 reflow and
appearance regression acceptance; 0.12 listening-policy tests on both
backends and actual background expiry; then 0.13 native SMIL fixtures,
original-book format-4 index verification and playback regression.

Final candidate:
    ~/tools/minstrel-ios8-build/audit/full-native/smil-v13-final/MinstrelText.ipa

SHA256:
    7ab2f7ebf619f52cb77631df4a6651ed0960467d8871475e8e01dfda3dc41737

### Fallback player seek bounds

The reused-player and newly loaded-player paths formerly allowed a cue beginning
up to 200 ms past the decoded duration to seek back into the previous audio.
Both now require a positive intersection between the cue and decoded media.
The 10 ms seek margin stops at the cue start for shorter playable tails.
The portable test-smil checks cover the position calculation. On hardware,
exercise paused and autoplay seeks on reused and newly loaded files with a
short final cue, and confirm the error state for a cue starting at EOF.
