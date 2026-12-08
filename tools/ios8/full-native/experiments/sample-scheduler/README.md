# Sample-clock playback experiment (iOS 8, ARMv7)

This is a separate application and does not replace RBPlaybackSession.
It tests the feasibility of moving from per-file AVAudioPlayer handoffs
to the iOS 8 AVAudioEngine/AVAudioPlayerNode scheduling APIs.

Build on dev with the existing iOS 10.3 SDK and ARMv7 Clang toolchain:

    python3 tools/ios8/full-native/experiments/sample-scheduler/build.py ORIGINAL.epub BUILD_DIRECTORY

The builder creates two small constant-amplitude PCM WAV files, then
copies two local Moby-Dick M4A resources into the standalone test IPA.
The source audio is not vendored in the repository. The test application
uses bundle ID local.dev.minstrelscheduler. It starts automatically on
launch, uses AVAudioSessionCategoryPlayback, mutes the main mixer, and
writes Documents/native-scheduler-result.plist on completion.

## Measured output

Both segments in each test are scheduled using scheduleSegment: with
atTime:nil before the player starts. The second segment therefore queues
after the first without a timer or completion-handler-controlled start.
Each segment contains exactly 22,050 frames, beginning at a nonzero file
offset. The tap captures the player node's first channel before the
muted mixer, using fixed-capacity memory and no file writes in the tap.

Actual iPad2,6 / iOS 8.4.1 results:

| Metric | PCM | AAC |
|---|---:|---:|
| Source sample rate | 44,100 Hz | 44,100 Hz |
| Source channels | 1 | 2 |
| Scheduled frames | 44,100 | 44,100 |
| Captured frames | 132,296 | 132,296 |
| Sample timestamp discontinuities | 0 | 0 |
| First scheduled segment alignment | 2,048 frames | 2,048 frames |
| Frames between synthetic markers | 0 | n/a |
| First-channel RMS reference error | n/a | 0.0 |
| First-channel RMS error near boundary | n/a | 0.0 |

The AAC reference is decoded independently through AVAudioFile, then
aligned with captured output using an energetic reference window. All
44,100 first-channel samples match in this specific test. The measured
signal RMS was 0.03917495, so this is not a silence-only comparison.

Peak process RSS: 9,027,584 bytes (8.61 MiB).
The first run demonstrated PCM success but rejected the actual stereo
AAC processing format; the corrected run accepts mono or stereo with
matching 44.1 kHz formats. Only the first channel is compared; right-
channel equality and mixed sample rates are not claimed. Physical speaker
output, sustained scheduling, clock recovery, engine configuration
changes, interruptions and background audio are not established by this
short test. Both real excerpts are 0.5 seconds, not long narration.

Raw device reports and test IPA:
    ~/tools/minstrel-ios8-build/audit/full-native/scheduler-v7/

The experiment was uninstalled from the iPad after its passing result
was exported. The normal Minstrel Text app and original EPUB remain.

## Integration architecture

Keep the existing RBPlaybackSession behavior as the compatibility path.
Introduce a backend interface with a single authoritative timeline:
open source segment, enqueue successor, play/pause, seek, query rendered
sample position, reset, and report route/engine errors. The host should
not know the implementation's AVAudioPlayer or AVAudioPlayerNode type.

Use an immutable queue of source-frame ranges with both source and
logical timeline coordinates. Collapse adjacent SMIL clips from the same
source where possible; preserve the individual cue mapping independently.
Use integer sample boundaries and explicitly test rounding at clip joins.
Retain each AVAudioFile until its rendered range is consumed; a scheduling
completion callback can occur before the samples are rendered and must
not be treated as evidence of playback completion. Protect all queued
resources in the bounded audio cache.

For compatible source formats, schedule successors sufficiently early to
avoid synchronous archive I/O or chapter rendering on the playback boundary.
The sample clock, not a timer's wall clock, drives cues, position persistence
and media metadata. Preparation must not start audio before the user requests it.
Invalidate pending segments on seek, interruption, route changes and book
switch, using a generation token. Keep the existing working backend for
unsupported format combinations or failed engine setup until a resampling
policy and recovery behavior are verified.

Before promotion:
- Prove both channels and multiple file/sample-rate combinations.
- Test long-running queue replenishment and cache resource lifetimes.
- Verify actual background playback, interruption, pause, seek and resume.
- Verify the source-frame clock against the SMIL timeline at every boundary.
- Compare memory, CPU, power and output continuity to the existing backend
  on the same hardware and same book. Do not equate render-tap timing with
  physical-speaker latency.
