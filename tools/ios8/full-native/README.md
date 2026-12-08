# Minstrel Text: zero-JavaScript rendering experiment

Target: iPad mini 1 (iPad2,6), iOS 8.4.1, ARMv7. This is a separate
experimental reader, not the current production Minstrel. It is intentionally
limited to the user's existing Moby-Dick (Frank Muller, read-along) EPUB.

## Build and installation

From the Minstrel repository:

    python3 tools/ios8/full-native/build.py

The IPA is written to:
    ~/tools/minstrel-ios8-build/audit/full-native/prototype/MinstrelText.ipa

Requires the existing ARMv7 Clang toolchain, iPhoneOS10.3 SDK, ldid, Python
and git. The builder checks full dependency revisions and clean reference
checkouts, and stages the required Objective-C sources and license notices.
DTCoreText 1.6.27 (9d2d4d2296e5d2d852a7d3c592b817d913a5d020) and
DTFoundation 1.7.5 (988a96d96e2136eecdfdf0b308f8d4cd7a748cf9) are pinned.
The build excludes DTFoundation's UIWebView category and removes the
redundant DTCoreText safeAreaInsetsDidChange method in the staged source.
The original reference checkouts are unchanged. The trimmed SDK produces
linker warnings about simulator-labeled stubs. ld64-609 required a stable
sorted object order and -no_deduplicate after crashing with the new parser.
The resulting executable has an iOS 8.0 minimum deployment command and was
installed and executed on actual iOS 8.4.1 hardware.

Bundle ID: local.dev.minstreltext; display name: Minstrel Text.
No bundled JavaScript or HTML app interface. Binary inspection found no
WebKit, JavaScriptCore, UIWebView, WKWebView or Cordova dependency/symbol.
The retained original reader and previous native WebKit build are unaffected.

## Architecture

- RBTextAudit: fixture-scoped EPUB package/spine and SMIL parsing using
  libxml2, archive-relative path resolution, XHTML conversion, cue matching
  and extraction through the existing native RBArchiveService.
- The structure/media cache lives within the experiment's app Caches
  directory. It extracts document resources and at most one audio file;
  the original 1.24 GB EPUB is read in its original shared location.
- DTCoreText builds styled attributed strings; unique custom attribute keys
  mark each SMIL fragment, including nested elements, so UTF-16 ranges can
  be recovered without searching for matching phrases. The source text is
  independently collected from XML and compared after whitespace and NFC
  normalization. This retains repeated references and reports differences.
- DTAttributedTextView lays out the text with Core Text. Native
  Core Animation rectangles are computed from line geometry. AVAudioPlayer
  currentTime supplies the playback clock; a 100 ms main-thread timer checks
  the active cue and updates native highlighting only on a cue change.
- UIKit chrome provides chapter switching and play/pause. The full audit
  is opt-in via --verify-native-text, not an ordinary startup requirement.

## Evidence from the physical iPad

Test launch argument: --verify-native-text.
Reports are written to the app Documents directory:
    native-text-playback.plist
    native-text-coverage.plist

The exported device reports, including per-chapter counts, are saved at:
    ~/tools/minstrel-ios8-build/audit/full-native/prototype/native-text-playback.json
    ~/tools/minstrel-ios8-build/audit/full-native/prototype/native-text-coverage.json

| Metric | Actual |
|---|---:|
| Initial structure preparation | 6.409 s |
| Chapter 1 render and audio extraction | 1.181 s |
| First native chapter ready, including preparation | 7.904 s |
| Chapter 1 cue text matches | 105/106 |
| Chapter 1 layout lines | 218 |
| Short muted playback | PASS, 0 to 4.301 s, s0 to s2, glyph rectangles present |
| Initial peak RSS | 17,350,656 bytes (16.55 MiB) |
| Full audit duration | 164.572 s |
| All synchronized chapters rendered | 137/137 |
| Nonempty cue ranges found | 10,181/10,181 |
| Exact normalized text matches | 9,961/10,181 (97.839%) |
| Source/rendered text differences | 220 |
| Missing ranges / failed chapters | 0 / 0 |
| Full-audit peak RSS | 23,699,456 bytes (22.60 MiB) |

Native screenshot was visually inspected: Chapter 1 heading and styled
prose render, with the expected phrase highlighted. The 220 mismatches
are a failed strict text-equivalence gate, not missing IDs. DTCoreText's
synthetic small-caps implementation uppercases text; Moby-Dick's original
CSS requests small caps on headings and elsewhere. Chapter 1's title
Loomings is one confirmed example. 126 chapters have one discrepancy and
11 have multiple discrepancies, notably chapters 40 (48) and 32 (26).
Further diagnostic categorization is needed before all mismatches can be
attributed to typography. Do not mark the strict fidelity test as passed.

An initial on-device crash was diagnosed during package/SMIL indexing.
Archive paths are now lexically resolved and NSError creation was moved
outside nested autorelease pools. Subsequent playback and the full audit
completed successfully.

The earlier native-host/WebKit variant measured 9.33-9.46 s and 60-65 MiB
peak RSS in individual runs. The new startup timing uses a different start
boundary and the prototype has less functionality. These are encouraging
measurements, not a controlled or feature-equivalent performance claim.

## Remaining architecture gates

This prototype does not implement full EPUB fidelity, generic safe EPUB
import, arbitrary valid SMIL, complex CSS/SVG/tables, native selection and
VoiceOver parity, text pagination, library or progress persistence, multi-
audio-resource and automatic chapter handoff, lock-screen/remote controls,
or long-duration/background playback. The full audit validates rendered
text ranges, not per-cue glyph geometry or every audio transition. It uses
the original local trusted fixture; do not treat it as a hardened reader for
arbitrary downloaded books. Source strings and rendered strings must have
separate semantic/presentation representations.

Next:
1. Classify every remaining difference, preserve exact logical text, and
   distinguish intentional font/case transformations from dropped content
   or incorrect range geometry. Add incremental audit checkpoints and
   per-cue diagnostics.
2. Port Readium SMIL semantics and test fixtures with strict timing/resource
   checks, then implement a native playback session with multiple resources
   and interruption-safe chapter transitions.
3. Validate publisher typography, native pagination, links, images, tables,
   selection and accessibility. Compare native visual output to Minstrel.
4. Repeat controlled performance tests; verify long-running playback and
   memory pressure, and only then promote the native reader.

No production app or original EPUB was replaced by this experiment.
