# Minstrel Text for iPad on iOS 6.1.3

**[Minstrel Text 0.39.1, build 41](MILESTONE-0.39.1.md)** targets iPad mini 1 on iOS 6.1.3. Tap a Storyteller title to read online, browse nearby sections while content loads and choose Download for a full offline copy. The [native reader](USER-GUIDE.md) adds study tools, illustrated book details, saved CSS, imported fonts, personal backups, downloads, streaming and a two-pane reading workspace. The [implementation checklist](IMPLEMENTATION-PLAN.md) tracks support and remaining limits for the original requests. See [building the iOS 6 reader](SOURCE-PACKAGE.md) and [validating the isolated Checks app over USB](REMOTE-VALIDATION.md). Use `--ios8` for the older secondary build configuration.

[0.39 online reading and iPad measurements](MILESTONE-0.39.md) · [0.38 validation record](MILESTONE-0.38.md)

**[0.36 baseline on iOS 8.4.1](MILESTONE-0.36.md).** The playback More drawer and the Reading place / Resume audio buttons are removed. Sleep and Follow are direct dock controls whenever narration is available. Follow Off restores the saved manual reading anchor without pausing audio; Follow On reveals the listening position without autoplay; Play starts/resumes audio independently. The dock is 48 pt at widths >=700 and 88 pt on narrower layouts, with 44-point targets. Reader 119/119, appearance 38/38, playback controls 32/32, storage 42/42, four focused gates, 13 host suites and 159-object reproducibility passed. The ordinary 0.35 database was preserved through in-place upgrade and two paused launches; the validation app was removed. See [0.36 device evidence](tests/evidence/0.36-device-results.json).

The [0.33 milestone](MILESTONE-0.33.md) added bounded forward/reverse section continuation, mirrored thumb controls and an idle-collapsing dock. Its acceptance results are historical; see 0.36 for current device evidence.

The [0.32 milestone](MILESTONE-0.32.md) introduced per-book continuous reading and accessible full-screen controls. Its acceptance results are historical; see 0.36 for current device evidence.

The [0.31 milestone](MILESTONE-0.31.md) records paragraph pagination and structured table details; the [0.30 milestone](MILESTONE-0.30.md) records page-edge and menu polish. Their independent device suites are historical rather than fresh 0.32 acceptance.

The 0.29 milestone mitigates the 0.28 paused-seek engine crash sequence by deferring cold file commands until explicit Play. Its 24 repeated paused seeks, PCM/AAC comparisons, delayed handoff cases, focused EPUB gates, reader and appearance tests passed. The root cause of the earlier crash remains unproven; physical and extended acceptance are still separate.

| Fresh 0.29 gate | Recorded result |
| --- | --- |
| Host and reproducibility | 14/14 suites; 159/159 objects and signed/unsigned ordinary IPAs reproduced. |
| Backend | 24 cold paused seeks; 120-second stereo PCM comparison; AAC, mixed-format fallback, resource retirement and delayed handoff passed. |
| Focused EPUB | P0 35/35 on each backend; listening 20/20 engine and 17/17 player. |
| Reader and appearance | Reader 99/99, nested controls 30/30, appearance 31/31. |
| Ordinary deployment | 0.28 to 0.29 in place; database byte-identical across installation; saved rows preserved through two paused normal launches and cleanup. |

See the [0.29 evidence](tests/evidence/0.29-device-results.json). The [0.28 milestone](MILESTONE-0.28.md) records the compact playback dock and earlier crash; the [0.27 milestone](MILESTONE-0.27.md) records the prior full EPUB matrix and observation-only previews. Those earlier results are not fresh 0.29 acceptance.

The [0.26 milestone](MILESTONE-0.26.md) records the application-owned standalone audiobook session, background playback, Now Playing/remote commands, sleep controls, ABZ lease handling and its MP3/M4B/ABZ acceptance. The [0.25 milestone](MILESTONE-0.25.md) and its [sanitized evidence](tests/evidence/0.25-device-results.json) record the earlier reader selection/caption overhaul. Earlier evidence remains in the [0.14 device report](MILESTONE-0.14-DEVICE.md) and [baseline summary](tests/evidence/0.14-device-results.json).

## Supported scope

Minstrel Text is an experimental native reader for local reflowable EPUBs, CBZ comics, standalone audio and ABZ audiobook archives. It renders XHTML spine sections with native text selection and supports timed SMIL passages alongside untimed sections. An explicit-URL OPDS catalog browser supports local acquisition. Device validation covers the Frank Muller Moby-Dick read-along and generated fixtures; compatibility with other publications depends on their markup, layout and media overlays.

Both EPUB audio backends support 0.5–2× pitch-preserving playback, explicit passage playback, seeking, −15/+30-second skips, and independent reading and listening positions. An ordinary text tap does not seek or start narration. The local library provides cached covers, metadata, sorting and separate reading/listening progress. Readers can set per-book appearance, display controls, a sleep timer and optional resume rewind. The persistent position key tolerates mount-device changes for the same local file. Replacing or copying a file can change its identity.

The 0.14 milestone introduced [rendered-text search](FULL-TEXT-SEARCH.md), [verified bookmark navigation](BOOKMARKS.md), [persistent highlights, notes, export and dictionary lookup](ANNOTATIONS.md), [local MP3/M4B playback](AUDIOBOOKS.md), [ABZ audiobook archives](ABZ.md), [CBZ reading](COMICS.md), [native OPDS browsing and downloads](NATIVE-OPDS.md), and catalog filtering by declared series, subject and language. Its native automated results cover reader UI, offline OPDS, archive validation and catalog workflows. Later Storyteller acceptance is recorded below. Fresh 0.26 standalone MP3, M4B and ABZ fixture playback is recorded above; broader media compatibility and manual physical interactions require separate acceptance.

### Everyday controls

Long press a word on the rendered page, then drag the in-page selection handles to adjust the selection. The selection menu offers **Copy**, **Define** and **Highlight**. When the selected passage has synchronized narration, **Listen from here** explicitly moves playback to that passage. An ordinary text tap only clears an existing selection; it does not seek, start audio or open a selection popup.

| Control | Purpose |
|---|---|
| **Library → Sources** | Open Audiobooks, Comics (CBZ), or Online catalogs. Now playing appears when a standalone item is selected. Returning to Library refreshes its local EPUB inventory. |
| **Contents** | Browse the publication's chapters and section links. Reader utilities are in Reading tools. |
| **More / Reading tools** | Open Search this book, Bookmarks, Notes & highlights, Select text, Links & media, Full screen and Reading help; Storyteller sync appears for an associated edition. Now playing reopens a selected standalone audiobook without changing playback. |
| **Aa / Reading appearance** | Adjust this book's typography, theme and display options. |
| **Playback controls** | Play/pause, skip back 15 or forward 30 seconds, seek, speed, Sleep and Follow. Follow Off restores the saved reading place; Follow On reveals the listening position without autoplay. Play starts/resumes audio independently. |
| **Read-along captions** | Show only the current verified narrated fragment, with native selectable text and scrolling for a long passage. |
| **Standalone player: Back / Done** | Leave the player screen while retaining the selected audio session and its playback state. |
| **Standalone player: Close audio** | Stop the selected audiobook and release its decoder and, after pending metadata work finishes, its extracted ABZ lease. |

On 0.27, the page count appears beside chapter context in the header. Previous/next page actions use the side margins on iPad layouts, with 44-point targets and a 48-point text gutter; the dedicated footer is retained only below 600 points. Full-screen keeps a compact page indicator and an explicit exit control.

The 0.26 standalone player provides Play/Pause, a source-time slider, −15/+30-second skips, speed, embedded chapter navigation, and a countdown or end-of-track sleep timer. Browsing Audiobooks does not pause EPUB narration. Explicit Play transfers audio ownership; opening a file or choosing a different ABZ track does not autoplay. The application session continues playback while browsing or backgrounded; the recorded 0.26 fixture runs verified the real background intervals listed above and return to each original process. See [AUDIOBOOKS.md](AUDIOBOOKS.md) and [ABZ.md](ABZ.md) for lifecycle and validation scope. ABZ next-track selection remains explicit; no automatic or gapless playlist progression is claimed.

Captions use the verified logical text associated with the current prerecorded EPUB Media Overlay fragment. They replace the ordinary page and its narration highlight while enabled; toggling the presentation does not seek, start audio or overwrite the independent reading position. Pause narration before selecting a caption so the next passage does not replace the selection. Loading and unavailable text have explicit states. This mode does not generate a transcript for standalone audio, invent word timing, or add text-to-speech. The [UI/UX research and design record](UI-UX-OVERHAUL-RESEARCH.md) distinguishes this behavior from Thorium's separate TTS overlay.

[Storyteller 2.14.23 is deployed on dev](STORYTELLER-DEV.md), with healthy startup and persistent database state verified through a controlled restart. One administrator account is now registered; Windows access uses port 18080. The 0.15 candidate implements browser-approved, HTTPS-only Storyteller sign-in and same-origin authenticated OPDS acquisition. The 0.18 candidate adds full-file verified acquisition and private edition association records; one synthetic read-aloud is registered on the server. The 0.21 isolated device run passed real-account authorization, verified acquisition and shared-sentence position round-trip/conflict acceptance. The 0.22 reader synchronization controls passed isolated native UI checks; live use through those controls and usable Keychain sessions remain pending; the [pinned integration assessment](STORYTELLER-INTEGRATION.md) records its API, edition verification, sentence precision and single shared-position model.

The [reading controls](READING-CONTROLS.md) and [playback guide](PLAYBACK-CONTROLS.md) describe earlier control validation. The [roadmap](ROADMAP.md) tracks remaining work. Build and milestone notes below include historical results.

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
The resulting executable has an iOS 8.0 minimum deployment command. The
0.13 executable was installed and executed on actual iOS 8.4.1 hardware.

Bundle ID: local.dev.minstreltext; display name: Minstrel Text.
No bundled JavaScript or HTML app interface. Binary inspection found no
WebKit, JavaScriptCore, UIWebView, WKWebView or Cordova dependency/symbol.
The retained original reader and previous native WebKit build are unaffected.

## Historical 0.1 architecture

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

## Historical 0.1 physical-device evidence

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

## Historical 0.1 architecture gates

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
during development. The builder used for this milestone retained unwind metadata and retried
in compilation order if the default lexical order crashed.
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

## Milestone 0.6: prepared decoder handoffs and native local library

The existing audio-clock session now supports one standby AVAudioPlayer.
A validated prefetched audio file is activated without enumerating the
cache or rewriting its receipt. Before the current chapter finishes,
the reader may also retain one prepared next-chapter attributed string.
It consumes prepared text only when the publication and target chapter
match. The prefetch and active-resource loaders remain serialized.
A caller-supplied member limit in RBArchiveService enforces the 64 MiB
audio slot limit before extraction, not after the temporary file is
created. Cache storage is still limited to two audio resources.

This optimization is not sample-accurate playback scheduling.
The boundary-to-play metric is measured with system uptime between
natural boundary handling and AVAudioPlayer.play returning success.
It excludes detection latency and does not measure output-device silence.

RBLocalLibrary enumerates regular .epub files directly in shared
Downloads and app Documents. The reader opens the selected file without
copying its archive. RBSelectionController provides searchable UIKit
lists for books and synchronized chapter titles. The selected book is
remembered only after a successful ordinary open; self-tests use isolated
positions and do not modify that preference. Each source identity scopes
its SQLite position. The original Moby-Dick reading-position key is retained
for migration compatibility. Only one publication cache is retained, so
switching books rebuilds the cache but does not erase their saved positions.

RBTextAudit now obtains the package title, creator, media-overlay
associations and spine order from the OPF. It reads chapter-level titles
from the EPUB navigation document (filename fallback). Publication index
format 2 includes metadata and navigation. The old format is reparsed
from verified structure resources. The cache paths/receipt names remain
unchanged to retain compatibility with the existing diagnostics.

Supported scope: local, trusted, reflowable EPUB 3 with spine-associated
SMIL documents containing timed text fragments and M4A or MP3 audio.
MP3 has not yet been device-tested. The reader rejects missing or invalid
timing/resources, shared overlay associations, fixed-layout metadata,
encrypted/obfuscated resources, and ordinary text-only EPUBs. Untimed
spine items are explicitly counted and omitted; fragment-level navigation
inside a chapter and the NCX fallback are not yet implemented. Local
XHTML resource checks and DTD restrictions reduce unintended resource
access, but this is not a security certification of arbitrary EPUBs.

### Physical device evidence

The 0.6 playback-engine build (before the library UI integration)
passed a 150-second actual background test with Settings in the
foreground: 150.379 s elapsed, 150.151 s audio advancement, Chapter 1 to 2
handoff, prepared text and decoder used, 0.179 s handoff processing time,
20.55 MiB peak process RSS. All playback test audio was muted.

The integrated library build passed the independent two-book fixture test.
The fixture has a different package directory, title, author, two SMIL
chapters, two navigation labels and repeated audio source. It uses a small
audio resource from the supplied local EPUB for testing only; the generator
does not distribute any source narration. The test discovers both books,
opens the fixture, selects its second chapter, saves cue 1 at 0.25 s,
opens the original book, and reopens the fixture at its saved position.
The fixture EPUB was removed from device Documents after verification.
The native table UI and actual touchscreen interactions are not separately
automated by this test.

The integrated immediate-seek transition regression passed all five
within-chapter boundaries and the Chapter 1 to 2 transition. All audio
resources were prefetched, but only two within-chapter decoders were
prepared when the test sought less than half a second before each boundary.
The observed boundary-to-play processing range was 0.044-0.996 s.

The final build's separate prepared-transition suite waited for the
standby decoder before seeking near the actual boundary.

| Boundary | Processing time |
|---|---:|
| Chapter 1 to 2 | 182.24 ms |
| Extracts | 44.47 ms |
| Chapter 77 | 44.88 ms |
| Chapter 122 | 45.31 ms |
| Chapter 126 | 43.89 ms |
| Epilogue | 44.50 ms |

All six transitions used prepared decoders, and the chapter transition
used prepared text. Peak process RSS: 25.86 MiB. Initial chapter
preparation: 3.85 s (individual warm-index run with audio extraction).
Pause/resume and native highlight checks passed. These are not controlled
acoustic gap measurements. Instant seeks without enough prefetch lead
time can still wait for extraction/decoder setup.

The final cached index was exported and independently checked against the
original OPF and SMIL XML: 137 synchronized chapters in exact spine order,
10,181 exact ordered cue records, 293 exact document-resource SHA-256
digests. The book has eight untimed spine items, explicitly omitted.

### Reproduce

    python3 tools/ios8/full-native/build.py --build ~/tools/minstrel-ios8-build/audit/full-native/final-v6

Test flags:
    --verify-native-endurance
    --verify-native-playback
    --verify-native-prepared
    --verify-native-library
    --verify-native-text

For endurance, bring Settings to the foreground after readyForBackground.
For the library test, generate the local fixture with
tests/make-library-fixture.py, copy Minstrel-library-fixture.epub into
the application's Documents, launch the test, and remove that fixture
after recording the result. Its position store is isolated.
The full text test requires the app to be foregrounded at initial launch.
One attempt timed out when the app was not foregrounded; the report is
retained separately.

The legacy ld64 crash workaround for this milestone also permitted a deterministic
reverse lexical object order, preserving unwind data. The final clean
build succeeded and was tested on the iPad. No production app or original
book was modified.

Evidence directories under ~/tools/minstrel-ios8-build/audit/full-native/:
- next-v6: 150-second background test, initial prepared-engine build
- library-v6: two-book fixture and immediate-seek transition results
- final-v6: final IPA, prepared transition results and index receipts

Remaining work: sample-accurate audio scheduling/output-gap measurement,
longer endurance beyond 150 seconds, real interruptions/lock-screen input,
ordinary EPUB and unsynchronized spine rendering, richer EPUB navigation,
full visual/accessibility fidelity, and multi-book cache policy.

Final integrated full-book audit (foreground relaunch after the first
automated launch timed out): 137/137 chapters, 10,181/10,181 verified
logical-text references, 9,961 raw matches, 219 verified small-caps
transforms, one verified inline object, zero missing ranges and zero
unresolved differences. Peak RSS 24.95 MiB; elapsed 332.279 s (not
a controlled rendering-speed benchmark).

Verified final IPA SHA256:
    be82031c4727ecc258c95b241aec438665d7843dc6d8522c8eca0abb9a338e38

Independent index verification:
    python3 tools/ios8/full-native/tests/verify-index.py ORIGINAL.epub AUDIT_DIRECTORY

The earlier native-host/WebView fallback also rebuilt on dev with the
optional archive member-size limit; its host bridge regression passed.
That fallback was not reinstalled.

## Milestone 0.7: complete reflowable spine and scheduled-audio feasibility

The publication index format is now 3. It includes every supported
XHTML spine item in package order, with an explicit empty cue array for
untimed sections. EPUB 2 NCX and EPUB 3 XHTML navigation are parsed into
fragment-aware native Contents rows, including nested labels and a
chapter fallback for items not represented in navigation. Nonlinear
spine items remain accessible manually; automatic narration skips these
supplements and untimed linear sections, such as part titles, and continues
with the next narrated section. After the last narrated section it stops and
displays the following text without autoplay. On a page before any listening
place exists, Play starts the next narrated section. A timing entry with
malformed, empty or out-of-range clip times loses only its own audio. The last open book is restored after an app
update moves the Documents folder to a new container. Fixed-layout and encrypted/obfuscated resources remain
unsupported. Supported EPUB 2 external doctype declarations are
recognized without loading their DTDs, and are removed from the XML
before rendering. Arbitrary external entities are not supported.

Text-only chapters leave the playback session idle and MediaPlayer
metadata cleared. They retain the same SQLite reading position schema:
an empty audio resource and fragment, zero cue offset, and a text anchor.
Reading a text-only book does not require opening an audio file. Timed
positions and the legacy Moby-Dick identity key are unchanged. Fragment
navigation resolves native range markers into page locations; if a marker
cannot be rendered, a visible status message indicates the limitation.

### Device evidence

Two synthetic, self-contained reflowable text EPUB fixtures (EPUB 2 with
NCX and standard XHTML doctype, and EPUB 3 with navigation) were generated
on dev, uploaded into app Documents, opened and removed after testing.
Both have two chapters and a nested navigation target, with no audio.

- The original publication now exposes 145/145 XHTML spine entries,
  137 synchronized and eight untimed. All eight formerly omitted
  sections produced nonempty attributed text, including etymology and
  endnotes. This is not a claim of correct table/SVG visual layout.
- EPUB 2 metadata, NCX navigation and text-only idle state passed.
- EPUB 3 text-only metadata/navigation passed.
- Native nested fragment navigation to Book/second.xhtml#middle passed.
- The SQLite position for that second chapter (text offset 5757, no audio)
  restored exactly after opening the other fixture and the original book.
- The prepared playback transition suite passed all six boundaries:
  chapter handoff 182.98 ms; five within-chapter file handoffs
  41.92-44.66 ms. Peak process RSS 26.05 MiB.
- Independent format-3 index verification matched the complete original
  spine, all 10,181 original cues, the navigation fragment IDs, and
  293 document-resource SHA-256 digests.

The new sample scheduler experiment independently demonstrated a
zero-frame join between two synthetic PCM files and an exact first-
channel PCM match between two queued real AAC segments and their decoded
reference. It ran muted on the physical iPad, with 8.61 MiB peak RSS.
See experiments/sample-scheduler/README.md for the test and integration
design. The main reader still uses the established AVAudioPlayer
backend. Sample scheduling is not yet a production playback feature.

### Reproduce

    python3 tools/ios8/full-native/build.py --build ~/tools/minstrel-ios8-build/audit/full-native/reading-v7

Generate fixtures:
    python3 tools/ios8/full-native/tests/make-plain-fixtures.py BUILD_DIRECTORY

Copy both named Minstrel-plain2-fixture.epub and Minstrel-plain3-fixture.epub
into the app Documents folder, then launch with --verify-native-plain-books.
This test uses an isolated SQLite database. It records
native-plain-result.plist. Remove the two test EPUBs afterward.
Use --verify-native-prepared and --verify-native-text for playback
and complete-spine renderer regressions.

Raw device reports, verified IPA, index/structure receipts:
    ~/tools/minstrel-ios8-build/audit/full-native/reading-v7/

Verified reader IPA SHA256:
    fc573d3572479b028e1844037e899b8fd4c539526b38285fe5d055e60f31d6ef

The main reader remains ARMv7 with iOS 8.0 minimum deployment, native
Core Text and AVFoundation, and no WebKit/Cordova/JavaScript dependency.
The new publication index is backwards-invalidated and reparsed without
altering ordinary SQLite reading positions. Untimed-section support is
limited to the tested reflowable XHTML subset; EPUB 2 named entities,
complex layout, native links/footnotes, actual rotation, typography
controls and accessibility require further work. No production app
or original EPUB was replaced by the scheduler experiment.

Final complete-spine renderer regression on the physical iPad:
145/145 rendered sections (137 timed, eight untimed), 10,181/10,181
verified logical-text references, 9,961 raw matches, 219 verified
small-caps transformations, one verified inline object, zero missing
ranges, zero unresolved differences and zero failed sections. Peak
process RSS 24.39 MiB; elapsed 332.376 seconds. The untimed-section
render check proves nonempty native output, not complete visual fidelity.
The automatic stop at an untimed linear section is implemented but has
not been separately exercised by a natural timed-to-untimed transition
test. True sample-scheduled playback integration remains a future gate.

### Spine item layout properties

On an OPF spine `itemref`, the native reader recognizes the exact
`rendition:layout-pre-paginated` token in the XML-whitespace-separated
`properties` list and rejects the book as fixed layout. A longer token
such as `myrendition:layout-pre-paginated` does not trigger this check.

Run the portable property test from this directory:

    cc -std=c99 -Wall -Wextra -Werror tests/test-package-properties.c $(pkg-config --cflags --libs libxml-2.0) -o /tmp/test-package-properties
    /tmp/test-package-properties

## Reproducing the ARMv7 IPA

Run `python3 tools/ios8/full-native/tests/check-reproducible.py` from the repository root.
It compiles two clean builds under different absolute paths, compares every object
and both complete IPA archives byte for byte, and prints their SHA-256 hashes.
It accepts the builder's dependency options, including `--refs`, `--toolchain`,
`--sdk`, and `--signer`. Use the same dependencies, Python, and zlib for both builds.

Clang runs in the staging directory with relative source and project include paths,
so file names in assertions stay stable. The linker uses reverse lexical
object order for every attempt, including retries after an ld64 crash. IPA entries use sorted names, the ZIP
epoch, and fixed Unix permissions. The build writes `MinstrelText-unsigned.ipa`
before ad-hoc signing the executable with ldid and packaging `MinstrelText.ipa`.

The native OPF reader takes manifest items and spine itemrefs from their direct
package sections and checks their XML namespace. Nested extension metadata
cannot add chapters or replace manifest entries. Embedded SVG raster images
prefer the SVG href attribute and also accept the XLink href namespace. Both
forms use the same bounded PNG/JPEG data-URI decoder.

### Standalone audiobooks

Open Library → Sources → Audiobooks to browse up to 500 top-level local MP3, M4B and ABZ files
in Downloads and app Documents. An [ABZ archive](ABZ.md) opens a playlist or numerically ordered track list and prepares only the selected audio member. Selecting a standalone file or archive track reads its embedded title,
artist, duration and up to 2,000 AVFoundation chapter markers. The player provides
back 15 seconds and forward 30 seconds whether or not markers are available.
Playback starts explicitly and pauses when
leaving the player, losing foreground activity, on interruption or on output
device removal. Resume positions are checkpointed every five seconds and on
pause or seek, separately from EPUB state. Speed uses the reader's 0.5–2×
chooser. Lock-screen controls and background playback are outside this milestone.

Host boundary test: compile and run tests/test-audiobook-time.c with a C compiler.
Metadata decoding, audio output, route changes and VoiceOver require runtime
verification on iOS.

The 0.19 candidate implements one explicit shared-sentence position transport with local/full remote edition checks, GET/POST, conflict retrieval, cancellation and uncertain-write handling. The real iPad HTTPS health diagnostic passed with the scoped development CA; normal certificate trust and the live account workflow were still gated at that checkpoint. See [0.19 milestone](MILESTONE-0.19.md).

Historical 0.20 checkpoint: real iPad normal-system-trust HTTPS and isolated live authorization started; at that checkpoint final authenticated acceptance was pending.

The [0.21 final acceptance](MILESTONE-0.21.md) corrects the stable server's ISO-8601 Last-Modified compatibility and records 11/11 live iPad assertions: device authorization, authenticated OPDS, verified EPUB acquisition, native sentence resolution, position publish/readback, older-conflict rejection and independent-anchor preview preservation. The validation app was removed and the ordinary 0.14 database preserved. Reader action/commit wiring was outstanding at the 0.21 checkpoint and subsequently implemented and tested with synthetic remote responses in 0.22.

The [0.23 live reader candidate](MILESTONE-0.23.md) compiles the end-to-end reader acceptance harness and passes all existing host and isolated physical-device suites. Live authenticated UI acceptance is still pending; the ordinary 0.14 reader and its database were preserved at that checkpoint.

The [0.24 selection milestone](MILESTONE-0.24.md) corrects the symbolicated iOS 8 touch crash and provides inline selection, Copy, Define and Highlight on the native rendered page. The first isolated build passed 85/85 physical-device reader assertions; the final debug-navigation build passed host/reproducibility checks but awaited repeat on-device testing after USB pairing recovery at that checkpoint.

The [0.25 UI/UX milestone](MILESTONE-0.25.md) separates Contents from Reading tools, keeps playback explicit, groups transport controls, adds verified prerecorded read-along captions, and revises library, note and standalone-player layouts. The 0.27 milestone adds a second reader-canvas density pass. The target remains legacy iOS/ARMv7 with development signing. Encrypted/DRM publications, broad EPUB visual conformance, physical accessory input, extended playback and full accessibility acceptance remain outside the established parity claim.
