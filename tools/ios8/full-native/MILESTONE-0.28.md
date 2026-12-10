# Minstrel Text 0.28 — compact playback dock

| Release field | Value |
| --- | --- |
| Installed development version | 0.28, build 28 |
| Target | iPad mini 1 / iPad2,6, ARMv7, iOS 8.4.1 |
| Branch | `ios8-modernization` |
| Starting revision | `3e9addaf9075480cea3d41b1d2c1fa4357216f7d` — accepted 0.27 source |
| Status | Installed in place; focused acceptance passed with an unresolved intermittent engine crash |

## Design change

The 0.27 phase removed the page footer and reclaimed 48 points of reading height. The next permanent footprint is the playback dock. On iPad widths, the dock now opens in a compact, single-row state:

- Play/Pause and skip-back remain separate 44 × 44 point targets.
- The source-time slider and current/duration labels share the same row.
- Skip-forward and playback speed remain directly available.
- A dedicated More button reveals secondary controls without navigating away.

The expanded panel adds Sleep timer, Reading place, Resume audio and Follow pages. It retains 44-point targets and groups the four actions in a centered, readable panel. The active sleep timer remains discoverable while collapsed through a small indicator and a VoiceOver value on More.

| Dock state | Width ≥ 700 pt | Width < 700 pt |
| --- | ---: | ---: |
| Compact/default | 52 pt | 132 pt, existing layout |
| Expanded | 104 pt | 132 pt, existing layout |

The compact wide layout recovers 36 additional vertical points compared with the 88-point 0.27 dock. The expanded panel is temporary; the default remains compact. Expansion is not persisted as book appearance and does not issue playback, seek, follow or position-write actions. The reader host reflows its page viewport around the same visible text anchor when the dock changes height.

## Implementation

- `RBPlaybackControls.h/.m`: compact and expanded states, one-row transport layout, secondary action panel, More state and accessibility, active sleep indicator, responsive narrow-width fallback.
- `main.m`: parent height follows the dock state; the reader lays out again while preserving its visible text anchor; expansion changes are announced to VoiceOver.
- `RBPlaybackControlsValidation.m`: responsive geometry, non-overlap, 44-point target, accessibility order, compact/expanded visibility, sleep indicator and expansion callback assertions.
- `RBReaderUIValidation.m` and `RBAppearanceValidation.m`: real reader More-button reflow assertions with paused and playing audio. The sleep indicator does not receive touch events.
- `build.py`: version metadata advanced to 0.28/build 28.

## Fresh verification and deployment

| Gate | Recorded result |
| --- | --- |
| Host and reproducibility | 14/14 host suites; 159/159 native objects and signed/unsigned ordinary IPAs reproduced. |
| Reader and nested UI | Reader 99/99; controls 30/30; captions 26/26; secondary UI 11/11; Keychain fallback 4/4. |
| Appearance and catalog | Appearance 31/31; catalog 40/40. |
| Dock reflow | Reader height 920 to 868 to 920 points; paused time and independent positions preserved. Active engine clock advanced continuously; positions retained. Both focused dock reflow checks used semantic anchor zero. |
| Focused EPUB | P0 35/35 on each backend; listening 17/17 on each backend after one engine retry. |
| In-place upgrade | 0.27 to 0.28; schema-5 40,960-byte database byte-identical immediately after installation; all three position rows retained through normal launches and cleanup. |
| Normal launches | Two distinct processes started paused, ready in 9.715 and 2.893 seconds. |
| Cleanup | Isolated validation bundle removed; ordinary 0.28 retained. |

Signed ordinary IPA SHA-256: `762164342ecdc7a93c8156bfee1c36f9e06593312a13322d29a66094e1dadeef`. The ordinary and validation executables are identical. The sanitized [device evidence](tests/evidence/0.28-device-results.json) records artifact digests, test results and launch receipts.

## Unresolved crash

The first focused listening-engine attempt crashed in the isolated validation app at phase zero. The symbolicated report records EXC_BAD_ACCESS (SIGSEGV) in libdispatch called from libAVFAudio AVAudioPlayerNodeImpl FileCommand Perform during realtime command destruction. The retry passed all 17 listening checks, including actual background sleep-timer behavior; both fallback gates also passed. The cause was not established, and no engine fix was made. This is a development deployment with a known unresolved stability finding, not a clean crash-free release claim.

## Remaining limits

The focused acceptance does not repeat standalone MP3/M4B/ABZ background/persistence, EPUB transition/preparation and 60-second lifecycle checks from earlier milestones. System screenshots were captured, but new compact/expanded observation-only previews and visual review were not completed. Physical finger comfort, actual rotation, VoiceOver speech/gestures, headphone/lock-screen input, competing audio sessions, prolonged playback and reboot restoration remain separate tasks.
