# Minstrel Text 0.29 - cold audio queue stability

| Release field | Value |
| --- | --- |
| Installed development version | 0.29, build 29 |
| Device | iPad mini 1 / iPad2,6, ARMv7, iOS 8.4.1 |
| Baseline | 26d0a6f855e28698722e68a25ac275317d5db181 (0.28) |
| Status | In-place development deployment; focused acceptance passed |

## Investigation and mitigation

The 0.28 isolated listening-engine crash was EXC_BAD_ACCESS in libdispatch called from libAVFAudio AVAudioPlayerNodeImpl FileCommand destruction. The main thread was replacing the graph for the first paused seek. That stack and the prior prefilled paused queue identify a vulnerable sequence, not a proven AVFoundation root cause.

The scheduler now resolves the source and frame map while paused without enqueuing file commands on a cold graph. Explicit Play primes the queue. A cold Play awaiting asynchronous lookahead enters Loading so the reader exposes cancellation. Warm resume, the source-frame clock, queue/refill limits and AVAudioPlayer compatibility remain intact. Graphs that have already played are not redesigned by this mitigation.

The listening validation requires zero scheduled segments on cold open and paused seek, then a nonempty queue with playback intent on explicit Play. The backend harness verifies 24 consecutive cold paused seeks across resources; it also exercises the existing controls, sample comparisons, fallback and resource-retirement cases.

The first revised harness run advanced 0.418 source seconds by its former 0.7-second checkpoint and failed its original threshold. The harness now explicitly measures cold Play latency, retaining a requirement of greater than 0.45 seconds source advance within a 2.1-second bound. Warm resume timing remains unchanged. The accepted cold run advanced 0.511 source seconds in 0.898 wall seconds. The failure and retry are both retained.

## Verification

| Gate | Recorded result |
| --- | --- |
| Host and reproducibility | 14/14 host suites; 159/159 objects and signed/unsigned ordinary IPAs reproduced. |
| Backend controls | 24 cold paused seeks, clock advance, pause/resume, synthetic interruption and route recovery, stale completion rejection, explicit compatibility, mixed-format fallback and third-resource retirement passed. |
| PCM | 5,292,000 stereo frames compared in the foreground over 120 seconds of source audio. Zero mismatched samples, timestamp discontinuities or underruns; at most two retained resources. |
| AAC | Both channels matched independently decoded reference samples; 176400 expected frames, zero RMS error. |
| Delayed handoff | Pause, stop, timeout and replacement-failure cases passed. |
| Focused EPUB | P0 35/35 on each backend; listening 20/20 engine and 17/17 player, with actual background sleep-timer tests. |
| Reader and appearance | Reader 99/99, nested playback controls 30/30, appearance 31/31. |
| Ordinary deployment | 0.28 to 0.29 in place. 40,960-byte database byte-identical across installation; 3 position rows preserved through two normal paused launches and cleanup. |
| Launch ready times | 3.138, 2.932 seconds. |
| Cleanup | Both isolated validation apps removed; ordinary 0.29 retained. |

Signed ordinary IPA SHA-256: `ced5b42ce8edd5cfec024812d12454077b1c06b11e32129b968122bda0f1beb0`. The reader and validation executables are identical. The sanitized [device evidence](tests/evidence/0.29-device-results.json) binds the exact artifacts and accepted run IDs. The separate backend harness contains local AAC inputs and is not included in the exported source or release package.

## Remaining limits

The observed crash has not been reproduced under the accepted 0.29 checks, but its underlying cause is unproven and this is not a comprehensive crash-free certification. The PCM test measures player-node samples, not acoustic output. The sustained run is foreground-only, and interruption/route cases use synthetic notifications. Full earlier EPUB transition/preparation/lifecycle, standalone audiobook and catalog matrices were not repeated. Physical touch ergonomics, actual rotation, VoiceOver speech/gestures, accessories, competing audio sessions, prolonged locked listening and reboot restoration remain separate tasks.
