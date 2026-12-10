# Minstrel Text 0.34 - supplemental acceptance (2026-12-10)

Fresh testing of the frozen 0.34 validation executable and installed ordinary reader. Tested source commit `6c5e590`; the ordinary and validation IPAs have the same executable SHA-256. No reader code, signing or ordinary installation changes were made.

| Standalone audiobook | Playback checks | Background seconds | Relaunch seed/restore |
| --- | ---: | ---: | --- |
| MP3 | 75/75 | 67.15 | 20/20 + 23/23 |
| M4B | 49/49 | 65.41 | 21/21 + 24/24 |
| ABZ | 50/50 | 66.32 | 21/21 + 24/24 |

Catalog: 40/40 passed. All 29 synthetic fixtures verified by exact readback. All six extended EPUB gates passed (standard and prepared transitions plus full background lifecycle, on both backends). Each transition run crossed five resource boundaries.

| Backend | Background seconds | Clock error (seconds) | Prepared handoff | Foreground follow |
| --- | ---: | ---: | --- | --- |
| AVAudioEngine | 60.04 | -0.227 | Passed | Passed, same process |
| AVAudioPlayer | 60.04 | -0.125 | Passed | Passed, same process |

All six standalone persistence seed/restore gates passed using distinct process IDs. Seed/restore establishes process relaunch, not device-reboot persistence.

The initial validation IPA upload stalled after iOS rejected a 65,536-byte transport message. The host USB service was recovered and the exact frozen IPA installed with 8 KiB AFC writes. No device restart or ordinary application reinstall occurred. A legacy-safe installer is retained in the supplemental runtime directory.

The ordinary app returned to its original process, and the isolated validation app was removed. The 40,960-byte reading database matched the pre-test and final release snapshot byte-for-byte; integrity passed and all three saved reading positions are intact.

Remaining manual/hardware scope: actual landscape appearance and physical rotation, finger touch ergonomics, spoken VoiceOver and accessibility gestures, physical accessories and real competing audio-session interruptions, prolonged locked listening and device-reboot restoration. Synthetic notification tests do not establish physical interruption or accessory delivery.

The original signed release archive remains frozen. This record supplements rather than replaces its initial acceptance evidence. See [sanitized results](tests/evidence/0.34-supplemental-device-results.json).

## Subsequent hardware acceptance

The genuine AVAudioEngine competing-session interruption and ordinary device-reboot restoration passed. A host-requested sleep did not produce the required app background transition; actual locked listening and physical UI checks remain unverified. The isolated validation reader is retained for manual observation. See [hardware acceptance](MILESTONE-0.34-HARDWARE.md).
