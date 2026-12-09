# Milestone 0.14 — automated acceptance on the physical iPad

Recorded 9 December 2026. **Minstrel Text 0.14 is installed in place on iPad mini 1 (iPad2,6), iOS 8.4.1.** The automated device suites below passed. Manual physical-interaction, extended endurance, live acquisition and interoperability acceptance remain incomplete. This is not a claim of full modern-reader parity.

- Candidate: reading-v14-cloud-20261209.
- Binary source: `f49a33cd06be216b2ce7fefdbcb98261d976e0f9`.
- IPA SHA-256: `4eb044a2be9797b4f0dd673f604d77856f4ecd716511fb088ac2b18ced435f3c` (908,557 bytes).
- [Original host/build and reproducibility receipt](MILESTONE-0.14.md) (historical pre-installation status).
- [Machine-readable device results](tests/evidence/0.14-device-results.json).

## Connection and data preservation

After Windows USB/IP sharing and trust approval, the Linux dev runtime reached the actual device. The distro libimobiledevice utility failed its legacy SSL session, so a dedicated Linux environment with the previously used pymobiledevice3 version 11.71.0 connected using the local /var/run/usbmuxd socket. No system-wide TLS settings were changed.

The initial developer-image upload and first app installation upload stalled. Device mux logs showed rejected 65,536-byte messages and missing packets. A device-local wrapper capped acknowledged AFC writes and paced raw developer-image writes in 8 KiB chunks. After restarting the Linux usbmuxd daemon, the IPA upload and in-place installation succeeded; the installation proxy confirmed 0.14. A further developer-image retry mounted the existing iOS 8.4 image successfully. No application source or binary was changed to recover this connection.

Before upgrading, 45 accessible application files (1,035,829 bytes) in Documents and Library/Application Support were backed up, and the exposed Preferences directory was empty. The ordinary schema-3 database passed SQLite integrity and exact readback checks. The original 1,235,991,820-byte Downloads EPUB remained present at the same size, with a matching-size existing host original. The host original was hashed; a new full device-book hash was not calculated. There was no uninstall, user-book replacement or database recovery write.

All 25 generated fixtures were verified byte-for-byte after upload. The ordinary database remained byte-identical to the backup after installation and after every isolated suite. Before ordinary launch, each uploaded fixture was checked against its exact local bytes and only those 25 fixtures were removed.

## Fresh automated results

| Suite | Result |
|---|---|
| Reader UI and rendered search, bookmark/annotation navigation, highlighting, selection, content and reflow | PASS; 52 true top-level boolean checks (excluding overall ok) |
| Native offline OPDS subreport | PASS; 27 checks, including validation, cancellation, publication and limits |
| CBZ | PASS; 21 checks |
| ABZ | PASS; 13 checks |
| SMIL compatibility | PASS; 20 checks |
| Appearance | PASS; 28 checks |
| P0 AVAudioEngine | PASS; 35 reader, 40 position/storage model, 21 controls checks |
| P0 AVAudioPlayer | PASS; 35 reader, 40 position/storage model, 21 controls checks |
| Listening policy AVAudioEngine | PASS; 17 checks including actual background |
| Listening policy AVAudioPlayer | PASS; 17 checks including actual background |
| Native catalog | PASS; 40 checks |

Every accepted report had a fresh run identifier. The native reader UI, appearance and comic controller tests use programmatic interactions/bounds on the physical device; they do not prove physical touch, rotation or VoiceOver speech. The OPDS tests use offline fixtures, not a live catalog. ABZ tests cover selected extraction, cache lease, resume identity, no autoplay and cleanup; they do not prove real-format playback or background/lock-screen audiobook support.

The first background-engine attempt correctly advanced 3.0418 source seconds, but the measured background interval was only 6.8278 seconds, below the harness minimum of seven. That failed receipt is retained. The successful repeats requested a 12-second Settings app switch and returned to the existing reader process:

| Measurement | AVAudioEngine | AVAudioPlayer |
|---|---:|---:|
| Actual background seconds | 13.4077 | 13.2467 |
| Source seconds advanced | 3.2044 | 3.0340 |
| Two-second countdown wall time at 2x | 2.1131 | 2.2818 |
| Countdown source seconds at 2x | 4.1332 | 4.4000 |
| Automatic rewind source seconds | 10.0000 | 9.8211 |

Both successful runs verified timer arming upon actual background notification, a pause before return, preserved independent reading position and paused source clock.

## Ordinary launch and migration

The first ordinary launch migrated the real SQLite database from user_version 3 to 5. All three original reading-position rows retained every saved field except the independently refreshed activity timestamp. The annotation and bookmark tables now exist. SQLite integrity passed on both normal launches, and the second process launch retained the same position fields.

| Normal launch | Ready seconds | Index / structure / audio cache hits | Chapter cue matches |
|---|---:|---|---|
| First | 4.4258 | yes / yes / no | 106/106 |
| Second | 3.4452 | yes / yes / yes | 106/106 |

No chapter issues were reported. The final normal startup selected AVAudioEngine, with playIntent=0, zero reported underruns and zero fallbacks. The iPad was left in ordinary reading mode.

Raw app backups, private databases, fixture manifest, transfer logs and device reports remain on dev at `~/workspace/minstrel-builds/device-v14-before.oqEl6o/`, not in the repository. The checked-in result JSON contains assertion receipts and hashes rather than user database rows.

## Remaining acceptance

- Physical touch/selection, VoiceOver speech/gestures, rotation, accessory controls, dictionary and share-sheet completion/cancellation.
- Real standalone audio and ABZ codec/lifecycle behavior, CBZ touch/zoom and sustained memory.
- Live OPDS transfers, actual filesystem/transport failure handling and old-system network compatibility.
- Extended synchronized playback, real interruption, book-wide visual coverage, a further physical reboot, cross-process appearance and a backup restoration exercise.
- Storyteller administrator onboarding, authenticated acquisition and client progress synchronization; server deployment alone does not provide these features.

See [the roadmap](ROADMAP.md) and [verification procedure](VERIFICATION.md).
