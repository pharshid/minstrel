# Minstrel Text 0.36 - simplified playback controls

## User-visible changes

The playback More drawer is removed. The separate top-toolbar More button remains the Reading tools menu and is not part of this change. The playback dock now exposes Play/Pause, skip back 15 seconds, the listening-position slider, skip forward 30 seconds, playback speed, Sleep and Follow at all supported widths. The Reading place and Resume audio buttons are gone.

At widths of 700 points and above the dock is a single 48-point row. Below 700 points it uses two 44-point rows, 88 points total. The first row contains the time/slider and Sleep; the second contains transport and Follow. All touch targets remain at least 44 points. Sleep's title shows the active countdown or section-end mode and its accessibility value describes timer and automatic rewind state.

Follow now expresses the reading/listening mode directly:

- **Follow Off** restores the previously saved manual reading chapter and anchor. It does not pause, seek or reset narration.
- **Follow On** reveals the saved listening position and lets narration move the displayed text. It does not start narration.
- **Play** starts/resumes the independent listening position. With Follow On the text follows it; with Follow Off the manual reading page remains in place.
- Manual scrolling and page navigation turn Follow off and record the new manual reading position.

The existing reading and listening anchors, resume mode and SQLite schema remain unchanged. No migration or destructive rewrite is required. Sleep countdown, stop-at-section-end and automatic rewind policy are unchanged.

## Device acceptance

| Gate | Result |
| --- | ---: |
| Host regression suites | 13 suites passed (12 native C suites and two offline OPDS unit tests) |
| Reproducible build | 159/159 native objects; signed and unsigned IPA archives reproduced across independent builds |
| Appearance and dock layout | 38/38 passed |
| Reader UI and annotation interactions | 119/119 passed |
| Playback controls | 32/32 passed, including all six widths (320, 375, 699, 700, 768, 1024), 44-point targets, VoiceOver order, direct Sleep/Follow, timer state, seek and removal of legacy actions |
| Position storage | 42/42 on each backend |
| P0 reading/listening integration | 37/37 on AVAudioEngine and 37/37 on AVAudioPlayer |
| Background listening | AVAudioEngine 20/20; AVAudioPlayer 17/17; same-process background intervals of 11.116 s and 10.949 s |
| Focused playback gates | 4/4 passed |

P0 tests explicitly cover Follow Off restoring the saved manual anchor without pausing or seeking, Follow On not autoplaying or overwriting that anchor, Follow On followed by Play resuming the saved listening position, and the same behavior after reopening. The two backends both pass these checks.

## Deployment and preservation

Minstrel Text 0.36 was installed in place over 0.35. The 40,960-byte schema-5 reading database was byte-identical immediately after installation. All three reading positions and all stored rows except normal update timestamps were retained through two normal launches and cleanup; SQLite integrity passed. Both launches started paused with an empty AVAudioEngine queue and completed in 3.143 s and 2.595 s. The isolated validation app was removed. The ordinary app remains 0.36.

A screenshot of the ordinary reader after upgrade was inspected; the new dock shows Sleep and Follow directly with no playback drawer. The top Reading tools menu remains available.

Physical touch ergonomics and spoken VoiceOver gestures were not repeated specifically for this dock revision. Their programmatic layout, labels and traversal order passed; actual finger feel and speech/gesture behavior remain manual acceptance items. Physical headphone/remote-origin behavior was not retested.

See [sanitized device results](tests/evidence/0.36-device-results.json) and [playback-control behavior](PLAYBACK-CONTROLS.md).
