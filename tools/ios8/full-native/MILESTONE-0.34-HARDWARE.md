# Minstrel Text 0.34 - hardware acceptance (2026-12-10)

Frozen reader and validation artifacts from `6c5e590`, supplemented by `5284d2e`, were tested on the physical iPad mini 1 (`iPad2,6`, iOS 8.4.1). No product source, signing or ordinary installation changes were made.

| Gate | Recorded result |
| --- | --- |
| Genuine competing audio session, AVAudioEngine | PASS: both actual AVAudioSession notifications delivered in background, 3.343 s interruption, 0.000 s paused clock drift, automatic resume in 0.320 s, same reader process. Separate muted probe activated and deactivated its nonmixing session; reader validator did not post the notifications. |
| Device restart | PASS: USB disconnect and paired reconnection observed. The ordinary 40,960-byte reading database was byte-identical after reboot before launch, integrity OK. |
| Ordinary post-reboot launch | PASS: fresh startup report in 10.460 s, same chapter and page count, paused startup, zero queued audio segments, all three reading positions retained. Only update timestamps changed. |
| Host-requested sleep endurance | NOT PASSED: diagnostics relay acknowledged Sleep, but USB disconnected and notification proxy terminated. After 195 s host elapsed and reattachment the fresh validator result explicitly failed: no app background transition within 60 s of ready. No 180-second playback measurement or independently observed lock interval. The same test process survived. This establishes that this remote sleep method did not supply the required lifecycle event, not that physical locked playback fails. |
| Final ordinary data audit | PASS: integrity OK, three saved positions, all stored rows except update timestamps retained, byte-identical to the post-reboot-launch snapshot. Ordinary app still 0.34. |

During the restart, USB/IP re-enumerated the iPad on a different export bus. The same iPad was reattached, and the original signed cached iOS 8.4 developer disk image was remounted with paced transfers after automatic discovery failed. An initial system Trust dialog blocked a fresh startup report; after it cleared the subsequent launch evidence passed. The attempted host sleep also disconnected USB; the same export was reattached without changing pairing. The competing-session probe was removed. The isolated 0.34 validation app is deliberately retained for physical observation and currently has a fresh active observer session, in portrait with playback paused. See the [physical acceptance checklist](HARDWARE-OBSERVATION-0.34.md).

Physical rotation, actual landscape appearance, finger ergonomics, spoken VoiceOver and gestures, 180-second physically locked listening, lock-screen/physical accessory commands, and genuine competing-session interruption on AVAudioPlayer remain pending. A validator timeout is retained as a failed attempt rather than a passing measurement; the earlier one-minute background tests on both backends remain valid. No acoustic-output claim is made for muted automated tests.

The original signed release archive remains unchanged. See [sanitized device results](tests/evidence/0.34-hardware-device-results.json).

## Completed physical observation and cleanup

The user completed the on-device checklist. The observer returned 23 events with no dropped events or write failures. Two paired rotations (portrait to landscape right and back) preserved chapter, stable text anchor, page containment and the paused source/chapter clock, with zero drift. The user reported the dock/navigation and VoiceOver checks completed without reporting defects. The report did not record VoiceOver running, a VoiceOver status event or an accessibility handler event; spoken labels and gestures remain uncorroborated by instrumentation.

Physical locking was reported by the user. The observer recorded 198.465 seconds of background playback before a real OS remote pause event, with 198.484 seconds of clock advancement at 1x (+0.019 s error). Playback was playing at both endpoints, on the same chapter. A later snapshot and the foreground return were paused. Total background interval was 200.858 seconds. The earlier failed software sleep attempt remains recorded. The system remote event is verified; its specific accessory or lock-screen origin is not independently identified. Endpoint clock evidence does not establish continuous acoustic output.

The ordinary reader returned to the existing post-reboot process. The isolated validation bundle was removed, leaving ordinary Minstrel Text 0.34. The database remained byte-identical to the post-reboot launch snapshot through cleanup; all three saved positions and integrity are preserved. No product code or release IPA changes were made.

Remaining coverage: independently corroborated VoiceOver activation and gesture/speech behavior, specific physical accessory commands and route changes, genuine competing-session interruption on AVAudioPlayer, and the other landscape orientation or rotation during playback (not observed in this session). The manual checklist is historical; the isolated app is no longer installed.
