# Native reader roadmap

**[Minstrel Text 0.39.1, build 41](MILESTONE-0.39.1.md)** targets iPad mini 1 on iOS 6.1.3. The reader opens supported Storyteller books over Wi-Fi, prepares nearby text and audio, and offers an optional adaptive offline download. See [the Windows server on dev](STORYTELLER-DEV.md). The [native reader](USER-GUIDE.md) adds study tools, illustrated book details, saved CSS, imported fonts, personal backups, downloads, streaming and a two-pane reading workspace. The [implementation checklist](IMPLEMENTATION-PLAN.md) tracks support and remaining limits for the original requests. See [building the iOS 6 reader](SOURCE-PACKAGE.md) and [validating the isolated Checks app over USB](REMOTE-VALIDATION.md). Use `--ios8` for the older secondary build configuration.

[Online reading in 0.39](MILESTONE-0.39.md) · [0.38 device record](MILESTONE-0.38.md) · [Remote launching in 0.37.1](MILESTONE-0.37.1.md)

## Historical baseline and open questions as of 0.36

Use the [implementation checklist](IMPLEMENTATION-PLAN.md) for the current scope and outstanding tests.

**[0.36 baseline on iOS 8.4.1](MILESTONE-0.36.md).** The playback More drawer and the Reading place / Resume audio buttons are removed. Sleep and Follow are direct dock controls whenever narration is available. Follow Off restores the saved manual reading anchor without pausing audio; Follow On reveals the listening position without autoplay; Play starts/resumes audio independently. The dock is 48 pt at widths >=700 and 88 pt on narrower layouts, with 44-point targets. Reader 119/119, appearance 38/38, playback controls 32/32, storage 42/42, four focused gates, 13 host suites and 159-object reproducibility passed. The ordinary 0.35 database was preserved through in-place upgrade and two paused launches; the validation app was removed. See [0.36 device evidence](tests/evidence/0.36-device-results.json).

The [0.33 milestone](MILESTONE-0.33.md) added bounded forward/reverse section continuation, mirrored thumb controls and an idle-collapsing dock. Its acceptance results are historical; see 0.36 for current device evidence.

The [0.32 milestone](MILESTONE-0.32.md) introduced per-book continuous reading and accessible full-screen controls. Its acceptance results are historical; see 0.36 for current device evidence.

The [0.31 milestone](MILESTONE-0.31.md) records paragraph pagination and structured table details; the [0.30 milestone](MILESTONE-0.30.md) records page-edge and menu polish. Their separate suites are historical rather than fresh 0.32 acceptance.

The 0.29 milestone mitigates the 0.28 paused-seek engine crash sequence by deferring cold file commands until explicit Play. Its 24 repeated paused seeks, PCM/AAC comparisons, delayed handoff cases, focused EPUB gates, reader and appearance tests passed. The root cause of the earlier crash remains unproven; physical and extended acceptance are still separate. See [0.29 evidence](tests/evidence/0.29-device-results.json). Prioritize manual dock and accessibility acceptance, long-duration/locked playback, real interruption testing and the remaining product gaps below.

The [0.26 milestone](MILESTONE-0.26.md) records the standalone audiobook implementation and its codec/background/persistence acceptance. The [0.25 milestone](MILESTONE-0.25.md) remains historical evidence for the earlier reader/caption overhaul.

The recorded 0.14 installed baseline passed [host/build and reproducibility checks](MILESTONE-0.14.md) and [automated physical-device gates](MILESTONE-0.14-DEVICE.md), including ordinary schema-5 migration and two normal launches. Manual and extended acceptance remain pending. The [0.22 reader Sync controls](MILESTONE-0.22.md) passed 77/77 isolated native UI assertions, including 20 synchronization checks, without replacing that baseline. [Baseline device results](tests/evidence/0.14-device-results.json) · [Historical 0.13 report](MILESTONE-0.13-DEVICE.md) · [Current verification procedure](VERIFICATION.md)

| Area | Implemented scope | Remaining work |
|---|---|---|
| EPUB narration | Pitch-preserving speed, explicit selection-menu Listen from here, seek/−15/+30 skips, independent positions; Follow Off restores reading and Follow On reveals listening without autoplay; Play is independent on both backends; sleep timer and automatic rewind; verified prerecorded EPUB fragment captions; all ten 0.27 EPUB regression gates passed | Long-duration and locked-device playback, physical accessory controls, real audio-session interruptions and reboot acceptance; representative caption publications and long passages; no generated audio-only transcripts, native TTS or inferred word timing |
| Reading workflow | Ordinary taps do not seek or start audio; long-press native selection with Copy/Define/Highlight and explicit Listen from here; Contents lists sections, Reading tools contains search/bookmarks/notes/utilities; 0.27 removes the page footer on iPad widths, moves page navigation into side margins and adds 48 points of reading height | Physical selection, VoiceOver speech/gestures, reflow and share-sheet acceptance on the installed candidate; portable annotation import and vocabulary tools |
| Local library | Metadata, covers, distinct reading/listening progress; searchable and sortable rows; series/subject/language organization; refreshed inventory on return; Sources opens audiobooks, comics and catalogs. Version 0.26 measures row content, keeps cover size independent of selection, and omits unused metadata/listening rows; fresh reader/catalog checks and library/player screenshots are recorded | Physical interaction acceptance; larger-catalog measurements, richer series ordering, narrator/duration sorting and collection editing |
| Standalone audio | Local MP3/M4B and selected ABZ tracks, M3U/M3U8 ordering, bounded extraction, embedded markers, source-time slider, −15/+30-second controls, speed and separate resume. Version 0.26 adds an application-owned player that survives screen dismissal, background lifecycle handling, Now playing reentry, shared media commands and countdown/end-of-track sleep. Fresh fixture codec, real background/return, ownership, lease and separate-process resume checks passed | Physical lock-screen/accessory controls and competing-session interruptions; representative codec/publication coverage, long-duration/reboot acceptance, richer metadata/artwork. ABZ next-track selection remains explicit; automatic and gapless cross-track playback are not implemented |
| Comics | Indexed CBZ reading, numeric ordering, lazy bounded images, zoom, page picker and independent resume | Physical image/zoom/rotation/memory acceptance; spreads, RTL page-order settings and richer comic metadata |
| Catalog acquisition | Native OPDS 1.2/2 subset, explicit navigation/pagination and bounded EPUB/MP3/M4B downloads; 0.21 live trusted HTTPS Storyteller authorization, protected catalog and exact read-aloud acquisition/association passed | Other authentication schemes, OpenSearch, resumable/background downloads and additional acquisition workflows; representative live-publication testing beyond the accepted synthetic fixture |
| EPUB fidelity | Local reflowable EPUB 2/3, SMIL, links/notes, bounded tables and static images/SVG | Fixed-layout EPUB; encrypted/obfuscated and DRM publications; broader CSS, complex SVG, MathML, ruby, vertical writing, bidirectional and CJK fidelity; representative visual corpus |
| Server synchronization | Local durable positions and explicit note export; [Storyteller 2.14.23 deployed on dev](STORYTELLER-DEV.md); 0.21 live edition revalidation, shared-sentence POST/GET/409 and independent-anchor preview checks passed | 0.22 reader pull/publish and preview/commit UI passed synthetic-response physical tests; run real authenticated acquisition and synchronization through those controls using the [reviewed API/identity contract](STORYTELLER-INTEGRATION.md); actual Keychain persistence remains rejected by current signing environment; representative multi-chapter and lifecycle acceptance, arbitrary locators, automatic sync and annotation sync remain separate |
| Product readiness | Bounded local resources, transactional migrations, host regression runner and deterministic ARMv7 build pipeline; shared native icons, grouped controls and focused component validation | Remaining manual/extended device acceptance, backup restoration exercise, localization, custom fonts, wider accessibility and performance coverage |
| Platform and distribution | Native UIKit/Core Text implementation for ARMv7; iOS 8.0 minimum deployment and physical iOS 8.4.1 target; custom native icons without an SF Symbols dependency; development signing | Legacy OS/API and toolchain limits; no established App Store distribution or usable Keychain persistence in the current signing environment |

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

### Historical 0.19 checkpoint

Private iPad Wi-Fi TLS 1.2 transport passed a scoped-CA health check. At that checkpoint, normal system trust approval and live authenticated actions were still pending. Position transport and edition revalidation were implemented with 24 native offline assertions; the remaining client work at that checkpoint was explicit reader actions, preview/commit integration, live authenticated acquisition and two-way position/conflict acceptance.

Historical 0.20 checkpoint: real iPad normal-system-trust HTTPS and isolated live authorization started; at that checkpoint final authenticated acceptance was pending.

The [0.21 final acceptance](MILESTONE-0.21.md) corrects the stable server's ISO-8601 Last-Modified compatibility and records 11/11 live iPad assertions: device authorization, authenticated OPDS, verified EPUB acquisition, native sentence resolution, position publish/readback, older-conflict rejection and independent-anchor preview preservation. The validation app was removed and the ordinary 0.14 database preserved. Reader action/commit wiring was outstanding at the 0.21 checkpoint and subsequently implemented and tested with synthetic remote responses in 0.22.

The [0.23 live reader candidate](MILESTONE-0.23.md) compiles the end-to-end reader acceptance harness and passes all existing host and isolated physical-device suites. Live authenticated UI acceptance is still pending; the ordinary 0.14 reader and its database were preserved at that checkpoint.

The [0.24 selection milestone](MILESTONE-0.24.md) corrects the symbolicated iOS 8 touch crash and provides inline selection, Copy, Define and Highlight on the native rendered page. The first isolated build passed 85/85 physical-device reader assertions; the final debug-navigation build passed host/reproducibility checks but awaited repeat on-device testing after USB pairing recovery at that checkpoint.

### 0.25 UI/UX and captions checkpoint

The [installed 0.25 development build](MILESTONE-0.25.md) gives ordinary touch and explicit playback separate meanings, keeps chapter navigation in Contents, moves utilities to More / Reading tools, and exposes Library Sources. It revises transport, appearance, library, notes and standalone-audio presentation, with shared iOS 8-compatible icons and −15/+30-second audio controls. Read-along captions show verified logical text from the current prerecorded EPUB Media Overlay fragment without replacing the saved reading location. They do not generate transcripts or word timing.

The reader harness adds 26 native caption checks and 11 secondary-UI checks, with controller integration and transport validation remaining separate gates. The reader gate passed 97/97 assertions, and all 14 additional runs passed. Both EPUB audio backends continued through actual one-minute background intervals and returned to the current narrated passage in the same process. Use the milestone for exact suite results, system screenshots and ordinary deployment evidence. Longer endurance and locked-device acceptance, physical gestures and VoiceOver, broader EPUB/DRM support, platform limits and secure-session signing constraints remain as listed above.
