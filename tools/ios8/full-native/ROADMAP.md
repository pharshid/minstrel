# Native reader roadmap

The installed candidate is 0.14. Its [host/build and reproducibility results](MILESTONE-0.14.md) and [automated physical-device gates](MILESTONE-0.14-DEVICE.md) passed, including ordinary schema-5 migration and two normal launches. Manual and extended acceptance remain pending. The [0.22 development candidate](MILESTONE-0.22.md) wires manual Storyteller Sync actions into the reader and passes 77/77 isolated native UI assertions, including 20 new synchronization checks, without replacing 0.14. [Current device results](tests/evidence/0.14-device-results.json) · [Historical 0.13 report](MILESTONE-0.13-DEVICE.md) · [Current verification procedure](VERIFICATION.md)

| Area | Implemented scope | Remaining work |
|---|---|---|
| EPUB narration | Pitch-preserving speed, tap-to-play, slider/skip, independent positions, resume/follow on both backends; sleep timer and resume rewind | Current-candidate endurance, physical controls, interruption and reboot acceptance |
| Reading workflow | Rendered chapter/book search with verified occurrences; exact bookmark navigation; persistent page/selection highlights, editable notes, dictionary lookup and JSON note export | Physical selection, VoiceOver, reflow and share-sheet acceptance; portable annotation import and vocabulary tools |
| Local library | Metadata, covers, reading/listening progress; series/subject/language organization; refreshed inventory on return | Larger-catalog measurements, richer series ordering, narrator/duration sorting and collection editing |
| Standalone audio | Local MP3/M4B playback and ABZ archive track lists, M3U/M3U8 ordering, selected-track extraction, markers, slider, speed and separate resume | Physical codec/lifecycle acceptance; background/lock-screen integration, richer audiobook metadata/artwork and automatic cross-track continuity |
| Comics | Indexed CBZ reading, numeric ordering, lazy bounded images, zoom, page picker and independent resume | Physical image/zoom/rotation/memory acceptance; spreads, RTL page-order settings and richer comic metadata |
| Catalog acquisition | Native OPDS 1.2/2 subset, explicit navigation/pagination and bounded EPUB/MP3/M4B downloads; 0.21 live trusted HTTPS Storyteller authorization, protected catalog and exact read-aloud acquisition/association passed | Other authentication schemes, OpenSearch, resumable/background downloads and additional acquisition workflows; representative live-publication testing beyond the accepted synthetic fixture |
| EPUB fidelity | Local reflowable EPUB 2/3, SMIL, links/notes, bounded tables and static images/SVG | Fixed-layout EPUB; broader CSS, complex SVG, MathML, ruby, vertical writing, bidirectional and CJK fidelity; representative visual corpus |
| Server synchronization | Local durable positions and explicit note export; [Storyteller 2.14.23 deployed on dev](STORYTELLER-DEV.md); 0.21 live edition revalidation, shared-sentence POST/GET/409 and independent-anchor preview checks passed | 0.22 reader pull/publish and preview/commit UI passed synthetic-response physical tests; run real authenticated acquisition and synchronization through those controls using the [reviewed API/identity contract](STORYTELLER-INTEGRATION.md); actual Keychain persistence remains rejected by current signing environment; representative multi-chapter and lifecycle acceptance, arbitrary locators, automatic sync and annotation sync remain separate |
| Product readiness | Bounded local resources, transactional migrations, host regression runner and deterministic ARMv7 build pipeline | Remaining manual/extended device acceptance, backup restoration exercise, localization, custom fonts, wider accessibility and performance coverage |

## Historical 0.13 release checklist

Checked items record the cumulative 0.13 run on iPad2,6 with iOS 8.4.1. For a new candidate, record its build identifier, IPA digest, device and results before carrying any check forward.

- [x] Run P0 on AVAudioEngine and AVAudioPlayer. Each passed 35 reader, 23 position/model and 21 controls/hit-testing assertions.
- [x] Run listening policy checks on each backend. Both passed 17/17, including actual background countdown. Audio was muted.
- [x] Run native content and SMIL fixtures. Content passed, including repeated exact-anchor reflow under programmatic bounds changes. SMIL passed 20/20.
- [x] Compare the exported index with the original EPUB. All 145 sections, 10,181 ordered cues and 293 resource digests matched.
- [x] Check ordinary cold and warm launches and restored position fields. Two launches retained the recovered position.
- [ ] Reboot the physical device again with the identity fix installed and verify the saved anchor.
- [ ] Verify appearance restoration across processes and brightness through actual background and foreground transitions.
- [ ] Exercise physical rotation, touch delivery, identified accessory controls and VoiceOver speech and gestures.
- [ ] Repeat long-duration playback and inspect rendering across the book on this candidate. Earlier endurance results are recorded in the [0.9 report](MILESTONE-0.9.md).

### 0.19 checkpoint

Private iPad Wi-Fi TLS 1.2 transport passed a scoped-CA health check. The user must approve the public development root for normal system trust before live authorization. Position transport and edition revalidation are implemented with 24 native offline assertions; the remaining client work is explicit reader actions, preview/commit integration, live authenticated acquisition and two-way position/conflict acceptance.

Historical 0.20 checkpoint: real iPad normal-system-trust HTTPS and isolated live authorization started; at that checkpoint final authenticated acceptance was pending.

The [0.21 final acceptance](MILESTONE-0.21.md) corrects the stable server's ISO-8601 Last-Modified compatibility and records 11/11 live iPad assertions: device authorization, authenticated OPDS, verified EPUB acquisition, native sentence resolution, position publish/readback, older-conflict rejection and independent-anchor preview preservation. The validation app was removed and the ordinary 0.14 database preserved. Reader action/commit wiring was outstanding at the 0.21 checkpoint and subsequently implemented and tested with synthetic remote responses in 0.22.

The [0.23 live reader candidate](MILESTONE-0.23.md) compiles the end-to-end reader acceptance harness and passes all existing host and isolated physical-device suites. Live authenticated UI acceptance is still pending; the ordinary 0.14 reader and its database remain preserved.

The [0.24 selection milestone](MILESTONE-0.24.md) corrects the symbolicated iOS 8 touch crash and provides inline selection, Copy, Define and Highlight on the native rendered page. The first isolated build passed 85/85 physical-device reader assertions; the final debug-navigation build passed host/reproducibility checks but awaits repeat on-device testing after USB pairing recovery.
