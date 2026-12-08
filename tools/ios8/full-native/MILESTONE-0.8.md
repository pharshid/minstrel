# Minstrel Text 0.8: scheduled audio and native reading

Verified on the physical iPad mini 1 (iPad2,6, ARMv7, iOS 8.4.1) on 2026-12-08.
The separate application remains `local.dev.minstreltext`; its minimum deployment
target is iOS 8.0. This milestone integrates the scheduler previously isolated in
`experiments/sample-scheduler`. The ordinary reader defaults to AVAudioEngine
and retains AVAudioPlayer as its compatibility backend.

## Playback architecture

`RBPlaybackSession` is the reader-facing facade and implements the
`RBPlaybackBackend` protocol. Publication extraction, chapter navigation,
persistence, UIKit, background handoff tasks and MediaPlayer integration stay in
the host. The two backend implementations own their respective decoders and
clocks. Commands, property reads and callbacks run on the main thread; archive
extraction and rendering run on the publication's serial worker.

- `RBScheduledPlaybackBackend` converts source clip boundaries to integer PCM
  frames, schedules `AVAudioFile` segments through `AVAudioPlayerNode`, and maps
  the rendered node sample clock onto the ordered SMIL timeline.
- `RBAudioPlayerBackend` retains the established player-based implementation.
  A caller can select it explicitly through `backendPreference`; the reader's
  diagnostic launch option is `--audio-player-fallback`.
- Automatic and AudioEngine preferences both permit compatibility recovery.
  A fallback retains the cue, source offset and playback intent. It remains in
  use for that session until the preference changes or a new session is created.
  Diagnostics expose the selected backend, fallback count/reason and previous
  backend diagnostics.
- The scheduler targets 30 seconds ahead, refills below 15 seconds, uses segments
  no larger than 15 seconds, and caps the queue at 128 segments. It retains at
  most two audio resources, including a standby file. Consecutive contiguous
  clips from the same source may share one scheduled segment.
- `protectedResources` gives the host an ownership snapshot before extraction
  or prefetch. The two-slot archive cache must preserve every resource held by
  a current, queued or standby decoder. Each extracted audio slot retains the
  existing 64 MiB limit.

Playback position comes from `playerTimeForNodeTime:`, not segment completion
callbacks. Logical position is bounded by the submitted schedule. Clock resets,
engine configuration changes and starvation are treated as recovery conditions,
rather than allowing elapsed silence to advance the book. Generations invalidate
stale asynchronous loads after a seek or backend replacement.

The scheduler accepts compatible mono/stereo decoded Float32 sources at
8–192 kHz. A channel-count or sample-rate change within one chapter selects the
compatibility backend. The existing tolerance for an encoded file ending up to
0.25 seconds before its SMIL endpoint remains explicit and diagnostic; a larger
mismatch fails rather than silently truncating the clip.

At the chapter endpoint the reader drains the route's reported presentation/output
latency plus two IO buffers before retiring the graph. The device reported about
47.87 ms on the tested route. Test taps can request an additional bounded
`diagnosticTailDrainSeconds`; the sample-comparison harness uses 0.5 seconds to
receive iOS 8's final batched tap callback. The ordinary reader uses zero
additional diagnostic drain. Neither drain advances the logical book position.

## Background playback and interruption handling

`RBAudioSessionCoordinator` tracks successful app-level Playback-category
activation across backend replacements and invalidates it on actual interruption,
media-services reset or activation/start failure. It deduplicates notification
invalidation by notification identity. This avoids redundant activation requests
during background handoffs.

For an incompatible successor format, an already-running healthy engine can
remain briefly as a silent predecessor while AVAudioPlayer prepares. Its source
queue, file references and standby file are released immediately. The facade
freezes a coherent cue/resource/time snapshot during replacement loading. It
retires the silent graph when the replacement starts, pauses, finishes or fails,
when the user cancels or supersedes the request, or after five seconds. A pending
pause preserves the frozen position until the delayed loader returns. A late
completion cannot restart a stopped session. Engine/configuration failures do not
use this graph-retention path.

Background execution also depends on the configured host. The reader already
provides finite background handoff tasks and native MediaPlayer integration.
The validation harness now uses those same host responsibilities. An earlier
minimal harness omitted them and failed to restart its player in the background;
that failure is retained as diagnostic evidence. The configured reader and
configured harness both passed. This does not establish that any single media
registration call is a universal AVAudioPlayer requirement.

On interruption begin, the scheduler freezes its rendered position and cancels
automatic progress. It resumes after an end event only when its saved playback
intent and ShouldResume permit it. Manual pause cancels that intent. An explicit
Play can reacquire audio even if no end notification arrives; a later end event
does not undo that user command. Route removal pauses playback. Graph rebuilding
preserves the logical source position.

Apple reference:
[Responding to audio interruptions](https://developer.apple.com/library/archive/documentation/Audio/Conceptual/AudioSessionProgrammingGuide/HandlingAudioInterruptions/HandlingAudioInterruptions.html).
The recovery implementation follows the distinction between an interruption
notification, the user's playback intent, and successful session reactivation.

## Native reading changes

The Aa panel provides Georgia, Palatino and Helvetica, a 16–36 point base size,
1.0–1.8 line spacing, and day, sepia and night colors. Appearance preferences
persist for ordinary reading. Reflow and viewport changes preserve the text
anchor, and typography changes keep the existing audio session.

Local images have bounded previews, alternate descriptions and native zoom.
Supported static SVGs render through Core Graphics; unsupported constructs show
a placeholder with a reason. Table details provide labeled, selectable rows and
explicit merged-cell/truncation notes. Footnotes open a selectable note panel
without losing the underlying position. Oversized readable notes are rejected,
and oversized table cells/captions remain visibly marked even when whitespace
normalization would otherwise conceal the extraction limit.

The Text button or a long press opens a native selectable UITextView. Visible
paragraphs on the paginated surface have accessibility elements and correct
viewport frames; controls have descriptive labels and usable touch targets.
Native custom actions cover paging, text selection and resources. These changes
are validated at the element/model level, with the physical-interaction limits
listed below.

See [reading controls and content support](READING-CONTROLS.md) for precise SVG,
image and table bounds, the selection model, and the reader-fixture procedure.

## Device evidence

All automated playback was muted. Sample comparisons inspect rendered PCM, not
microphone recordings or acoustic speaker output. Reports are stored under
`~/tools/minstrel-ios8-build/audit/full-native/`.

| Check | Result | Evidence directory |
|---|---|---|
| Full book logical-text audit | PASS: 145 sections, 137 timed + 8 untimed; 10,181/10,181 references; zero missing/mismatched ranges or failed sections; 203.970 s; 50,061,312-byte peak RSS | `reading-v8/text-audit` |
| Real book transitions | PASS: five within-chapter file changes plus Chapter 1→2; all prepared decoders used; chapter text prepared; host chapter handoff 231.04 ms; zero engine underruns/fallbacks | `reading-v8/prepared-final` |
| Actual system interruption | PASS: separate nonmixing app interrupted audio for 3.3338 s; paused clock drift zero; automatic resume 0.2229 s after end; reader backgrounded and stayed on engine | `reading-v8/real-interruption` |
| Reader background format fallback | PASS: one engine→player switch; 44.1→48 kHz AAC fixture; endpoint 36.75 s; 21.837 s in background; maximum observed backwards step 0.091 ms | `reading-v8/background-fallback` |
| Harness background format fallback | PASS: one engine→player switch; 27.305 s in background; final 36.75 s endpoint; predecessor fully retired | `backend-v8/background-fallback-hosted` |
| Delayed fallback controls | PASS: frozen loading position, pause with late load, stop with late load, five-second graph retirement, replacement failure cleanup | `backend-v8/handoff-controls` |
| Seeking and recovery controls | PASS: paused cross-file seeks, stale-load generations, logical skips, pause/resume, synthetic interruption cases, explicit Play without end, late end ignored, old-route pause; forced player and mixed-rate recovery; A→B→A→C uses three loads and at most two files | `backend-v8/controls-final-hosted` |
| Final stereo AAC comparison | PASS: 176,400 frames/channel across eight AAC clips; maximum, RMS and boundary error zero in both channels; zero timestamp discontinuities | `backend-v8/aac-final-hosted` |
| Final sustained PCM comparison | PASS: 120 s, 5,292,000 frames/channel, zero mismatches/errors in either channel; zero timestamp discontinuities/underruns; 104.221 s background; 160 cues; two asset loads, two retained files, max queue 42; 9,097,216-byte peak RSS | `backend-v8/sustained-final` |
| Final reader background endurance | PASS: 180.021 s background, 179.767 s logical advancement including Chapter 1→2; 230.93 ms prepared handoff; prepared text/decoder used; zero underruns/fallbacks; two cached audio resources; 27,123,712-byte peak RSS | `reading-v8/lifecycle-final` |
| Final native reading UI | PASS: fonts/spacing, text and anchor preservation, portrait/landscape bounds, SVG color/geometry, images, footnotes, native selection, labeled tables, visible accessibility elements, local fragments, timed→untimed transition, whitespace-heavy note rejection and table truncation; 28,512,256-byte peak RSS | `reading-v8/ui-final` |

The compact [device evidence receipt](tests/evidence/0.8-device-results.json)
records the run IDs, assertions, relevant metrics and production-source hashes.
The background result's 0.255-second difference includes the prepared chapter
handoff; it is not a measurement of cumulative sample-clock drift.

Seeking now preserves the prepared successor while reopening the current source
in an empty graph, and cache extraction preserves the successor's prefetch marker.
The final endurance run confirmed both prepared decoder and prepared text use.

The text audit distinguishes 9,961 exact normalized matches, 219 verified
small-caps transformations, and one verified inline object. Those categories
are checked transformations, not ignored mismatches.

A zero within-chapter `lastHandoffSeconds` means the next resource was already
scheduled; it is not an acoustic gap measurement. Chapter transitions still use
the host's prepared text/file handoff and a new graph. The 231.04 ms number is
host processing time, not measured speaker silence.

The book-wide audit, prepared-boundary suite and actual interruption run used the
0.8 reader with the same core scheduler/renderer before the final fallback and
readable-limit assertions were added. Its tested IPA is retained in
`reading-v8/text-audit/MinstrelText-tested.ipa`, SHA-256
`3f22e71cec29e66b77127254c2545d1fed984bc6bd37811d31a690e73cace45f`.
The later changes affect compatibility replacement, bounded readable-note/table
extraction, and tests; the final UI and playback checks use the integrated build.

## Reproduce

Build the reader with the existing pinned ARMv7 toolchain and dependency checkouts:

```bash
python3 tools/ios8/full-native/build.py \
  --build ~/tools/minstrel-ios8-build/audit/full-native/reading-v8
```

The builder stages 111 Objective-C compilation units, applies the bounded
DTCoreText image-cache changes only to the staged copy, and retains the pinned
dependency revisions. Legacy ld64 may need the builder's deterministic object
order retry. The final 530,702-byte package contains a native UIKit/Core Text interface.
Independent Mach-O/plist inspection confirmed ARMv7, iOS 8.0 minimum deployment,
the audio background mode, no direct WebKit/JavaScriptCore/Cordova linkage, and
no bundled JavaScript/HTML interface files. See `reading-v8/binary-verification.json`.

Relevant reader launch options:

| Option | Purpose |
|---|---|
| `--verify-native-text` | Initial muted narration/highlight check, then complete-spine text audit |
| `--verify-native-prepared` | All six real-book prepared audio transitions |
| `--verify-native-endurance` | Direct controls, synthetic interruptions and three-minute actual background chapter handoff |
| `--verify-native-reader-ui` | Synthetic reader features and readable-limit regressions |
| `--verify-native-real-interruption` | Observe actual begin/end notifications from the separate interruptor |
| `--verify-native-background-fallback` | Mixed-rate AAC fixture in the actual reader |
| `--audio-player-fallback` | Force the compatibility backend for diagnostics |

For background tests, wait for a fresh `readyForBackground` progress record and
bring Settings to the foreground without terminating the reader. For the actual
interruption test, wait for `readyForInterruptor`, then launch
`local.dev.minstrelplaybacktests --interrupt-other-audio`. That mode plays a
muted nonmixing session for about three seconds and deactivates it with
NotifyOthersOnDeactivation; the reader's observer does not post test notifications.

Generate the background fixture with:

```bash
python3 tools/ios8/full-native/tests/make-background-fallback-fixture.py \
  OUTPUT_DIRECTORY/Minstrel-background-fallback-fixture.epub
```

This generator requires ffmpeg with AAC encoding support. It creates its own
stereo tones at 44.1 and 48 kHz and does not use or distribute narration.

`tests/export-device-report.py` reads only named reports from the selected test
bundle, writes both plist and JSON, and fails on a missing device file. Use the
device Windows Python environment that provides pymobiledevice3. Inspect the
run ID, mode and timestamps before accepting a result; an older result may remain
on the device while a new test runs. Pass `--expect-run-id` and `--expect-mode`
to reject a stale or unrelated report before overwriting local evidence. A foreground relaunch with
`--no-kill-existing` can be needed after a developer launch on this iOS version.

See [the playback harness](experiments/playback-validation/README.md) for exact
sample comparison modes, fixture provenance and diagnostic-drain interpretation.

## Final package and remaining scope

Final reader IPA:
`~/tools/minstrel-ios8-build/audit/full-native/reading-v8/MinstrelText.ipa`

SHA-256:
`11b71f785e44623d617d5f6cdcb56dbfb996d146d8f1afd071c0ddf7cbbf8d0d`

This is a bounded native reflowable EPUB reader, not general browser layout.
Fixed-layout/encrypted publications, arbitrary CSS/SVG, and all SMIL variants
are outside its accepted scope. The sample-clock evidence covers the tested
PCM/AAC schedules. MP3, other hardware routes, physical headphone removal,
lock-screen button interaction, hardware rotation and live VoiceOver gestures
were not separately exercised in this milestone. Media-service reset rebuilding
exists but was not tested by deliberately resetting the device's media server.
Endurance is minutes, not an overnight soak.

The original Moby-Dick archive, saved ordinary reading positions and the other
reader applications are preserved. Test fixtures use isolated positions or no
ordinary position store, and the standalone interruptor/test app can be removed
after exporting the evidence.

Final cleanup is complete: the three new fixture EPUBs and standalone validation
application were removed, the 0.8 reader was launched normally and left paused
on the original book, and all four reader applications remain installed. The
original archive is still 1,235,991,820 bytes; device free space is 5,260,091,392
bytes. The final device/normal-launch receipts are included in the evidence JSON.
