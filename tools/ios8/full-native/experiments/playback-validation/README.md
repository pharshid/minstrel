# Playback backend validation on iOS 8

This separate, muted device application tests the production playback facade,
AVAudioEngine scheduler, AVAudioPlayer compatibility backend, and shared audio
session coordinator. It links the production source files rather than a second
implementation of their playback logic. Its bundle identifier is
`local.dev.minstrelplaybacktests`; the output is `PlaybackValidation.ipa`.

The target is the ARMv7 iPad mini 1 running iOS 8.4.1. The earlier
[sample scheduler experiment](../sample-scheduler/README.md) established a short
two-segment scheduling proof. This harness adds sustained queue replenishment,
both-channel sample comparisons, seeking, interruption handling, resource
retirement, and compatibility handoffs.

This document describes test procedures and assertions. Final measured results,
build fingerprints, and the milestone test matrix belong in the main
[native reader README](../../README.md) and its exported device reports.

## Build and launch

From the repository root on the configured `dev` runtime:

```bash
python3 tools/ios8/full-native/experiments/playback-validation/build.py \
  '/home/pharshid/Lab-Files/Moby-Dick (Frank Muller, read-along).epub' \
  /home/pharshid/tools/minstrel-ios8-build/audit/full-native/backend-v8
```

The builder uses the existing toolchain under
`~/tools/ipad-reader-build/`: `toolchain/linux/iphone/bin/clang`,
`sdk/iPhoneOS10.3.sdk`, and `ldid`. It compiles the production playback sources,
`RBMediaControls.m`, and this directory's `main.m`. The build creates its own
synthetic audio fixtures and copies the two local AAC resources needed for the
compressed-audio comparison.

For the established WSL/Windows USB setup:

```bash
MINSTREL_VALIDATION_BUILD=/home/pharshid/tools/minstrel-ios8-build/audit/full-native/backend-v8
MINSTREL_USB_PY=/mnt/c/Users/Pharshid/AppData/Local/ipad-transfer/venv/Scripts/python.exe

"$MINSTREL_USB_PY" -m pymobiledevice3 apps install \
  "$(wslpath -w "$MINSTREL_VALIDATION_BUILD/PlaybackValidation.ipa")"

"$MINSTREL_USB_PY" -m pymobiledevice3 developer dvt launch \
  'local.dev.minstrelplaybacktests --controls-only'
```

Use a fresh launch for an independent run. The harness waits until the application
is active before starting its first phase. A background-ready report additionally
requires at least 0.3 seconds of real clock advancement. An interruption during
a sample comparison fails that measurement explicitly; recovery is tested in the
separate control/interruption modes. If the developer launch leaves the app
inactive, foreground it with `developer dvt launch --no-kill-existing` and its
bundle ID before accepting the readiness report.

## Modes

| Argument | Scope |
| --- | --- |
| `--sustained-only` | Plays 160 alternating 0.75-second stereo PCM segments, for 120 seconds of source audio. Compares every expected frame in both channels while the production scheduler replenishes its queue. Checks sample-clock monotonicity, tap timestamps, underruns, asset requests, and retained resources. |
| `--aac-only` | Plays eight alternating half-second excerpts from two real AAC files. Compares both captured channels with independently decoded references, including the segment boundaries. |
| `--controls-only` | Exercises paused opening, cross-resource seeking, pause/resume, logical skips, stale-load invalidation, synthetic interruption and route notifications, explicit Play without an Ended notification, and ignoring a late Ended notification. It then runs explicit AVAudioPlayer selection, mixed-format fallback, and third-resource retirement. |
| `--handoff-controls` | Delays the incompatible-resource completion until engine playback has advanced, then holds the replacement asset load. Checks frozen cue/resource/time during Loading, pause and stop cancellation, ignored late completions, the five-second silent-graph limit, and cleanup when the replacement fails. |
| `--retirement-only` | Plays `A → B → A → C` through the scheduler. Checks that loading C protects the reused A resource, retires B, keeps at most two resources, and finishes without an underrun. |
| `--background-fallback` | Plays 36 seconds of repeated A clips followed by a 48 kHz source. The incompatible source is discovered during lookahead after foreground playback has begun. Verifies that compatibility playback continues in the background and reaches the publication endpoint. |
| `--interrupt-other-audio` | Runs a separate controller that activates a nonmixing, muted audio session for approximately three seconds, then deactivates it with notification to other audio sessions. Use it while the actual reader is playing to provoke real system interruption notifications. |

Without an argument, the harness runs sustained PCM, AAC, controls, explicit
compatibility playback, mixed-format fallback, and resource retirement in
sequence. The delayed-handoff and real-interruption modes are separate runs.

`--backend-trace` may accompany a validation mode when investigating a startup
failure. It enables the production backend's small diagnostic breadcrumb file;
normal reader launches do not write those breadcrumbs.

## Fixtures and comparison method

The synthetic 44.1 kHz stereo WAV markers have deterministic, distinct
channel/frame values. The PCM comparison uses nonzero source offsets and repeated
resource switches, so dropped, duplicated, reordered, or incorrectly selected
frames change the expected signal. It compares streaming samples with bounded
capture state rather than retaining a complete two-minute recording.

The AAC excerpts come from the user's local source EPUB. Each reference is read
independently through `AVAudioFile`; the captured stream is aligned using an
energetic reference window before both channels are compared. The reference
energy check prevents a silence-only comparison from passing accidentally.

The extra compatible C marker tests ownership and retirement. The 48 kHz marker
tests fallback when source formats within one chapter are incompatible with the
scheduler's established format.

The book and extracted AAC resources are local test inputs. Do not vendor or
distribute them with the repository or publish an IPA containing those excerpts.
The builder generates synthetic markers locally; audio binaries are not needed
in source control.

## Scheduler and end-of-stream expectations

Since 0.29, cold paused opens and seeks resolve the source/frame map without queuing file commands. Explicit Play primes the initial queue; pending Play enters Loading. The control harness verifies 24 consecutive paused seeks with zero queued commands, then requires more than 0.45 source seconds of advancement within a 2.1-second cold-start bound. Warm resume retains the previous timing check. The delayed-handoff tests request the incompatible successor after explicit Play, not during the cold paused open.

During playback, the production scheduler normally keeps approximately 30 seconds queued and
replenishes below 15 seconds. It retains at most two source resources and caps
queued segments at 128. Contiguous clips from one source can share a scheduled
range; cue mapping remains separate. Completion callbacks are not evidence that
samples have finished rendering.

The authoritative position is the player node's sample clock. Logical book time
is bounded by scheduled source frames and clamped at the chapter end. Before
retiring the graph at end-of-stream, production waits through:

```text
max(outputNode.presentationLatency, audioSession.outputLatency)
+ 2 * audioSession.IOBufferDuration
```

The PCM and AAC capture phases additionally set
`diagnosticTailDrainSeconds = 0.5`. This is an explicit measurement allowance for
delivery of the last tap batch on the old OS. It does not extend the source
timeline or weaken the expected-frame comparison. The normal reader leaves it
at zero. Reports expose `productionTailDrainSeconds`,
`diagnosticTailDrainSeconds`, and `endDrainFrames` separately; the diagnostic EOF
interval must not be interpreted as source-clock drift.

Tap output verifies samples at the player node. It does not measure the acoustic
output of the physical speaker or establish gapless chapter-to-chapter output.

## Background and interruption procedure

The harness must match the reader's host lifecycle for a comparable background
test. The current version includes finite background tasks around asset handoffs
and installs the production `RBMediaControls` adapter, including remote-control
registration and Now Playing publication. This complements the audio background
mode and the playback session activated while the app is in the foreground.

An earlier minimal scaffold omitted that host integration. Its background
engine-to-player test failed even though the same mixed-format scenario completed
in the actual reader. That discrepancy is part of the investigation record; it
does not establish that remote-control registration is a universal
AVAudioPlayer API requirement. The host-matched harness source used during this
investigation was recorded with `main.m` SHA-256 prefix `ba4bf5a11426`. Use the
final artifact receipt and test matrix to identify later builds.

For a background run:

1. Launch `--sustained-only` or `--background-fallback` in the foreground.
2. Read the fresh progress report and wait for `readyForBackground = true`.
3. Foreground another application, such as Settings, without terminating or
   relaunching the validation app.
4. Leave it backgrounded through the scenario and retrieve the final report.
   Verify the recorded background observation and duration as well as `ok`.

Use the real reader as a separate integration gate for chapter handoff and
publication/cache behavior. The standalone loader uses bundle resources; it does
not exercise EPUB extraction or SQLite reading-position persistence.

For the real interruption probe, start narration in the actual reader, then
launch the validation app with `--interrupt-other-audio`. Pair the probe's
activation/deactivation report with reader-side evidence of pause, preserved
position, and resumption. Probe success alone does not establish reader recovery.
The ordinary controls mode uses synthetic notifications and is reported as such.

## Reports and interpretation

The validation app writes these files in its Documents directory:

- `native-backend-progress.plist`: current phase, step, readiness, and diagnostics.
- `native-backend-result.plist`: final outcome and per-scenario evidence.
- `native-backend-trace.plist`: optional backend breadcrumbs.
- `native-interruptor-progress.plist` and `native-interruptor-result.plist`: the
  separate real-interruption probe's reports.

Associate reports with their `runID` and `startedAt` values. A previous result
file is not the result of a new run that is still in progress. Export reports
before uninstalling the validation app.

For compatibility handoffs, inspect the fallback reason and count, frozen
position, session-activation diagnostics, and graph-retirement fields. A healthy
engine graph may be retained briefly only for an incompatible-source fallback:
its source queue is canceled, mixer muted, and file references released while
the replacement loads. The hold is bounded to five seconds. Engine/configuration
failures do not use that retention path. Pause, stop, superseding requests, and
replacement terminal states must retire it, and canceled late loads must not
restart playback.

Record measured results with the exact installed build. Keep sample comparison,
actual background operation, synthetic notification handling, and real system
interruption evidence distinct in the final test matrix.
