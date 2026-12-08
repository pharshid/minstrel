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

## Milestone 0.3: verified logical text and native playback session

The 0.1 results above are the historical baseline. The current build
replaces the view-controller-owned AVAudioPlayer and timer with the
independent main-thread RBPlaybackSession. Its host supplies resources
through an asynchronous asset loader, using the existing serial archive
queue. The playback session owns the audio clock, ordered cue progression,
seek, pause/resume, asset changes, and end-of-chapter events. Generation
tokens reject stale asynchronous completions. A 50 ms timer runs only
during playback, with native audio-clock observations rather than elapsed
wall time. Interruption and route-change handlers are implemented, but
real interruption/background behavior is not yet device-validated.

The pinned DTCoreText staging changes retain a unique original-text
provenance marker on each synthetic small-caps run. The audit verifies the
actual transformed glyph string against its source run before reconstructing
the logical string. Both native and synthetic small-caps paths use the
same whitespace normalization as ordinary text. The independent source
model represents line breaks and inline objects explicitly; this does not
prove that SVG images or complex layout are correctly drawn.

### Physical iPad results

Full-book logical audit on build 0.2 (same text engine as 0.3):

| Check | Result |
|---|---:|
| Chapters rendered | 137/137 |
| Exact normalized text matches | 9,961 |
| Verified synthetic small-caps differences | 219 |
| Verified inline-object difference | 1 |
| Total verified logical text matches | 10,181/10,181 |
| Missing ranges / unresolved differences / failed chapters | 0 / 0 / 0 |
| Full audit time | 179.234 s |
| Full audit peak process RSS | 25,632,768 bytes (24.45 MiB) |

The old raw string equality count remains 9,961. No broad case-insensitive
comparison or arbitrary removal of text is used to achieve the logical
match result. The audit records per-chapter results and incremental progress
every five chapters.

Build 0.3 playback suite on the same physical iPad, muted:

| Test | Result |
|---|---|
| Initial playback / cue changes / glyph highlight | Pass (0 to 4.187 s, s0 to s2) |
| Chapter 1 to Chapter 2 automatic handoff | Pass |
| Extracts opening-to-narration audio resource handoff | Pass |
| Chapter 77 audio resource handoff | Pass |
| Chapter 122 audio resource handoff | Pass |
| Chapter 126 audio resource handoff | Pass |
| Epilogue-to-ending audio resource handoff | Pass |
| Pause holds clock / resume advances clock | Pass |

The resource tests seek close to the actual clip boundary, then allow
ordinary playback to cross it; they check the next expected cue, resource,
native highlight rectangles and advancing audio time. They are not an
endurance test, not a test of every chapter boundary, and not a measurement
of gaplessness. The five measured seek-to-observed-handoff durations
were 0.800-1.576 s, including the remaining clip time, extraction,
player initialization and observation of playback in the next asset.

First chapter ready: 7.868 s including indexing; initial peak process
RSS 17,268,736 bytes (16.47 MiB). Peak across transition suite:
25,260,032 bytes (24.09 MiB). These are individual device runs, not a
controlled performance study.

Run:
    python3 tools/ios8/full-native/build.py --build ~/tools/minstrel-ios8-build/audit/full-native/playback-v3

Install the resulting MinstrelText.ipa with the existing USB helper.
Launch with --verify-native-text for the text audit, or
--verify-native-playback for the real resource/chapter transition suite.
Ordinary launch uses neither flag and does not start audio automatically.

Raw .plist and JSON reports, tested IPA and build logs:
    ~/tools/minstrel-ios8-build/audit/full-native/playback-v3/
The text audit report is copied from the preceding build with identical
text-rendering and audit implementation; it was not rerun under 0.3.

Verified IPA SHA256:
    27e625217b5443815943547fb6b06c4246dba9c2941a096858e93542be1300d7

ARMv7 minimum iOS 8.0, no bundled JavaScript/HTML interface and no
direct WebKit, JavaScriptCore, UIWebView or Cordova linkage/symbols found.

### Remaining gates

The logical-text gate for this fixture is now complete. General EPUB
parsing and SMIL conformance remain limited to the known local book.
Full visual fidelity (especially SVG, tables, CSS and native pagination),
text selection, accessibility, font/orientation regression tests,
cache reuse, persistent reading positions, remote/lock-screen control,
actual audio interruptions, background playback and endurance testing
remain open. The next architectural priority should be native pagination,
persistent publication/reading state, and bounded cache reuse, followed
by broader EPUB conformance and playback quality tests.

Minstrel Text 0.3 is installed separately. The original book and other
reader apps remain untouched; normal launch was requested after testing.

## Milestone 0.4: native pagination, durable positions and reusable publication cache

The reader now has a line-based RBPageMap built from the actual
DTCoreText layout geometry. The scroll view acts as a line-aligned
page viewport; page controls and horizontal swipe gestures navigate
its ranges. The following page's partial lines are masked and the
last page is padded when necessary. An oversized line/attachment
uses continuous scrolling instead. Narration follows the current
cue's first page; manual page navigation pauses audio. A cue that
spans several pages is not yet timed at sub-cue granularity.

RBReadingStore uses SQLite 3 with explicit transactions and synchronous
FULL commits. Reading positions store a UTF-16 text anchor independently
of the narration chapter, resource, cue ID/index and elapsed cue offset.
The current renderer version and source identity scope the stored
position. Page numbers are computed, not persisted. Positions are saved
on page navigation, pause, chapter changes, background notification and
every ten seconds during playback. Ordinary startup restores without
autoplay. Tests use an isolated SQLite database. This is not yet a
general multi-publication library or migration of the old WebView
reader's saved positions.

RBTextAudit now caches document resources, a binary publication index
and at most one audio resource. SHA-256 receipts cover cached files
and index data, tied to the source file's size/inode/device/mtime identity
and the structure manifest. Cache records are atomically written after
successful extraction/validation. Missing files trigger reconstruction;
a bad index can be reparsed from valid resources. Cache reuse assumes
a trusted source publication, not an adversarial filesystem; source
identity is not a full EPUB content hash. No additional full EPUB copy
is made.

### Physical iPad results

| Test | Result |
|---|---|
| Chapter 1 page map | 8 pages, 218 native layout lines, full range coverage |
| Forward/backward turns and final page viewport | Pass |
| Text-anchor mapping at a shorter viewport height | Pass |
| SQLite write and process-relaunch restoration | Pass |
| Restored position | Chapter 1 cue 12, 0.25 s into cue, text offset 3141 |
| Structure/index/audio reuse after restart | Pass |
| Missing stylesheet recovery | Pass; cache rebuilt from source |
| Cached SMIL timeline vs independently parsed original | 10,181/10,181 |
| Cached structure SHA-256 vs original archive members | 293/293 |
| Native cue highlight and Chapter 1 to 2 transition | Pass |
| All five actual audio-resource boundaries | Pass |
| Pause and resume | Pass |

A screenshot of the restored third page was inspected on the actual iPad.
The shorter-viewport check exercises the page-map algorithm, not a physical
rotation; full orientation and font-size UI regression tests remain open.

| Startup case | Initial chapter ready |
|---|---:|
| 0.3 baseline | 7.868 s |
| 0.4 structure/audio cache only | 7.150 s |
| 0.4 with parsed index, write test | 2.543 s |
| 0.4 with parsed index, restore test | 2.574 s |
| 0.4 cold missing-resource reconstruction | 9.875 s |

These are individual physical-device measurements, not controlled
benchmark averages. Warm-startup peak process RSS in the two final
storage tests was about 16.68-19.45 MiB; the transition suite peaked at
25.36 MiB. The additional validation and cache digest creation increase
cold reconstruction time. Seek-to-observed-handoff durations in the
transition suite ranged from 0.97-2.20 s, including the end of the clip
and the next audio resource's extraction/verification. Gapless playback
has not been established.

### Reproduce

    python3 tools/ios8/full-native/build.py --build ~/tools/minstrel-ios8-build/audit/full-native/reading-v4

Install MinstrelText.ipa with the existing USB workflow. Test flags:
    --verify-native-cache-repair
    --verify-native-storage-write
    --verify-native-storage-restore
    --verify-native-playback

The cache-repair test deletes only a known extracted stylesheet inside
this app's own cache. Run the write and restore tests in sequence
using separate process launches; they never overwrite ordinary
reading positions. Ordinary launch uses no test flags.

The legacy ld64 toolchain exhibited intermittent ARMv7 link crashes
during development. The builder retains unwind metadata and can retry
in deterministic compilation order if the default lexical order crashes.
The final executable was built, installed and tested on the iPad.

Verified IPA SHA256:
    fae3a6f36a5afb4cb7aebd75b456aa5ec8aaedc0ad5e31e7d6f8a92435f8ffba

Raw device reports, cached-index receipts, tested IPA and build logs:
    ~/tools/minstrel-ios8-build/audit/full-native/reading-v4/

The rendering engine remains the 0.2/0.3 version that passed the earlier
full logical-text audit; the full audit was not repeated for 0.4.
The actual cached timeline and document-resource checksums were independently
compared with the original EPUB on dev. ARMv7, minimum iOS 8.0, with
no bundled JavaScript/HTML interface and no direct WebKit, JavaScriptCore
or Cordova dependency.

### Remaining gates

Full visual fidelity, SVG/tables, selection, accessibility, actual
device rotation, font controls, broader EPUB/SMIL conformance,
background/lock-screen playback, interruptions, prefetch/gapless
transitions and endurance testing remain open. Minstrel Text 0.4 is
an experimental local reader for the known Moby-Dick fixture.
The source EPUB and other installed readers were not modified.

## Milestone 0.5: background playback and bounded audio prefetch

RBMediaControls is an independent MediaPlayer adapter. It registers
play, pause, toggle, skip forward (30 s) and skip backward (15 s)
commands using iOS 8-compatible APIs. Now Playing metadata uses
the ordered chapter timeline rather than the current file's clock.
Chapter-relative skips can cross audio-file boundaries. The application
declares only the audio background mode; finite background tasks protect
chapter/audio handoffs and are ended when the next audio is ready.
Cue updates in the background track the fragment and page without
redrawing the reader. Foreground activation refreshes the highlight.

The native archive cache now retains the active audio plus one next
resource. The committed slot limit is 64 MiB per file (128 MiB total).
Receipts carry the existing source identity and a verified SHA-256 for
each file; the old single-slot receipt is migrated when applicable.
All cache operations use the existing serial worker, with the current
resource protected during prefetch. Prefetch failures leave the active
resource intact; normal loading can retry. The prefetch slot size is
checked after the bounded archive extraction, not before allocation of
temporary disk space. This remains a trusted-publication prototype.

### Physical iPad results

Build 0.5 tested on iPad2,6, iOS 8.4.1, with muted playback.

| Test | Result |
|---|---|
| MediaPlayer registration and published metadata | Pass |
| Play/pause and +/-30/15 second handlers | Pass (direct handler invocation) |
| Audio interruption pause and permitted resume | Pass (synthetic notification) |
| Audio route loss pause | Pass (synthetic notification) |
| Actual background playback (Settings foreground) | 60.046 s, 59.122 s audio advancement |
| Chapter 1 to 2 handoff in actual background | Pass; prefetched resource used |
| Foreground chapter handoff regression | Pass; prefetched resource used |
| All five actual within-chapter resource boundaries | Pass; 5/5 prefetched |
| Cache slots during boundary tests | 2 |
| Pagination and SQLite write/restore | Pass; cue 12, 0.25 s, text offset 3141 |

Peak process RSS was 20.33 MiB during the actual background test and
25.69 MiB across the playback transition suite. Observed seek-to-handoff
durations were 0.80-2.10 s, including the remaining clip time and
observation interval. Eight prefetch completions and six activations
were recorded in the transition suite. These figures are individual
runs, not controlled gap or performance measurements.

Actual physical lock-screen/Control Center button delivery, real system
interruptions and headphone unplugging, background-task expiration and
long-duration endurance remain unverified. The one-minute background
test is not a full-book endurance test. The background chapter handoff
was not proven gapless. No full logical-text audit was repeated; its
renderer is unchanged from the previously verified milestone.

The restore test initially stalled because the launched process was
suspended on the home screen. Bringing that process into the foreground
produced a fresh passing restore report. The resulting 103-second
wall-clock measurement is excluded from startup benchmarking.

### Reproduce

    python3 tools/ios8/full-native/build.py --build ~/tools/minstrel-ios8-build/audit/full-native/lifecycle-v5

Launch flags:
    --verify-native-lifecycle
    --verify-native-playback
    --verify-native-storage-write
    --verify-native-storage-restore

For the lifecycle test, wait for the progress report's
readyForBackground flag, then bring Settings to the foreground.
The app writes native-lifecycle-progress.plist and
native-lifecycle-result.plist. A normal launch never starts narration
automatically. Tests preserve ordinary SQLite reading positions.

Raw reports, build logs and verified IPA:
    ~/tools/minstrel-ios8-build/audit/full-native/lifecycle-v5/

Verified IPA SHA256:
    abf9e9ee6d90de84806c2324ef4658ddf2872ced6e0da44429e01866ca17aa4a

ARMv7, minimum iOS 8.0, audio background mode, no bundled JavaScript or
HTML app interface and no direct Cordova/WebKit/JavaScriptCore linkage.
The original book and other applications remain untouched.

Next architectural gates: measured gapless transition scheduling and
long-duration playback; general EPUB/SMIL library support and native
publication navigation; visual fidelity, orientation/font reflow,
selection and accessibility. Avoid promoting this experiment to the
primary reader until those requirements are validated.
