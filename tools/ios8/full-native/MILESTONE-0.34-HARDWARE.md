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
