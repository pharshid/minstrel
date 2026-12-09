# Native reader roadmap

The installed 0.13 candidate is reading-v13-identity. The cumulative device run supersedes the earlier host-only candidate record. [Device report](MILESTONE-0.13-DEVICE.md) · [Hardware results](tests/evidence/0.13-device-results.json)

| Priority | Delivered scope | Remaining work |
|---|---|---|
| P0 | Pitch-preserving speed, tap-to-play, slider and skip controls, independent positions, resume and follow on both backends | Extended endurance and physical interaction checks |
| P1 | [Metadata catalog, covers and progress](MILESTONE-0.10.md), [per-book appearance and display controls](MILESTONE-0.11.md), [sleep timer and resume rewind](MILESTONE-0.12.md), [SMIL clock parsing and bounded duration probes](MILESTONE-0.13.md) | Wider EPUB/SMIL coverage and visual fidelity |
| P2 | Initial bookmark capture/list/jump/delete workflow and bounded portable search scanner | Physical bookmark acceptance; search UI and rendered-range mapping; dictionary, notes, permanent highlights and standalone M4B/MP3 playback |
| P3 | | Fixed-layout EPUB, CBZ, ABZ, Storyteller/OPDS and progress synchronization |

## Release checklist

Checked items record the cumulative run on iPad2,6 with iOS 8.4.1. For a new candidate, record its build identifier, IPA digest, device and results before carrying any check forward.

- [x] Run P0 on AVAudioEngine and AVAudioPlayer. Each passed 35 reader, 23 position/model and 21 controls/hit-testing assertions.
- [x] Run listening policy checks on each backend. Both passed 17/17, including actual background countdown. Audio was muted.
- [x] Run native content and SMIL fixtures. Content passed, including repeated exact-anchor reflow under programmatic bounds changes. SMIL passed 20/20.
- [x] Compare the exported index with the original EPUB. All 145 sections, 10,181 ordered cues and 293 resource digests matched.
- [x] Check ordinary cold and warm launches and restored position fields. Two launches retained the recovered position.
- [ ] Reboot the physical device again with the identity fix installed and verify the saved anchor.
- [ ] Verify appearance restoration across processes and brightness through actual background and foreground transitions.
- [ ] Exercise physical rotation, touch delivery, identified accessory controls and VoiceOver speech and gestures.
- [ ] Repeat long-duration playback and inspect rendering across the book on this candidate. Earlier endurance results are recorded in the [0.9 report](MILESTONE-0.9.md).
