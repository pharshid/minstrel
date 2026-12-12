# Minstrel Text 0.37, build 37

**Development candidate • 12 December 2026**

Host checks and packaging passed. Minstrel Checks installed on an iPad mini 1 (iPad2,6) running iOS 6.1.3, build 10B329. A completed on-device reliability report and interactive acceptance are still required. The ordinary reader was not installed on this device.

[Results and IPA checksums](tests/evidence/0.37-host-results.json) · [Build instructions](SOURCE-PACKAGE.md) · [Verification](VERIFICATION.md) · [Offline guide](USER-GUIDE.md) · [Implementation plan](IMPLEMENTATION-PLAN.md)

## R1 changes

- The library, OPDS downloader and reader use the same EPUB package checks. They distinguish known limitations from malformed packages and from publications that need more inspection. A local multiple-rendition book can open the primary package. OPDS declines an unverified acquisition. Fixed layouts and encryption declarations receive a reason. Later resource errors can still prevent opening.
- Reading progress uses the saved manual text offset and measured lengths of linear sections. Supplements keep the last main-text position. Listening progress remains separate. Only **More → Mark as finished** at the end of the last main section declares completion. Moving back changes the reading place again.
- Idle measurement uses the reader’s own text coordinates, skips illustrations, yields to playback and stops on a memory warning. One pass considers up to 256 sections with 512 KiB per section and 8 MiB of source in total. Foregrounding or reopening permits another pass. Normal rendering also fills lengths. Until every required length is known the library can show section information alone.
- Archive extraction writes a separate generation, checks free space, lengths and CRCs, then publishes a completed cache. Recovery can discard interrupted work and retain a prior usable generation. Active leases keep needed files available.
- **Library → Sources → User guide** and **More → User guide** open nine searchable offline topics. The separate [fixture guide](R1-FIXTURES.md) explains the eight synthetic books.

The schema-5 reading database is unchanged. Back up the entire container, including the reading database, preferences, original books and `Library/Application Support/Minstrel/library-v1.sqlite`. The latter now records completion and the last main-text place across visits to supplements. Clearing derived metadata preserves those records. Replacing a file or changing its identity can require a new reading record.

## Two ARMv7 configurations

| Capability | Classic build for 6.1.3 | Default build for iOS 8 |
|---|---|---|
| Compiler and app minimum | iOS 6.1, including 6.1.3 | iOS 8.0 |
| Dialogs and sharing | Native modal tables and iPad popovers | System alerts and presentation controllers |
| Reading and captions | Core Text and pre-TextKit controls | Original UIKit and TextKit path |
| Accessibility | Ordered elements, labels and standard controls. Fixed system interface sizes with adjustable book text | Dynamic Type, Bold Text and custom VoiceOver actions |
| Audio | AVAudioPlayer and legacy remote events. Speed changes on screen | Scheduled engine and player fallback, command center |
| Foreground networking | NSURLConnection with the system trust store | NSURLSession |

The classic transport can fail against services requiring newer TLS or root certificates. It rejects the optional alternate-CA diagnostic. Test live access separately. The app does not weaken certificate checks. Interface behavior, remote controls, audio quality and server compatibility still need device checks.

## Verification record

- Sixteen C suites, eight Python unit tests and the synthetic SQLite recovery check passed on dev. Address and undefined-behavior sanitizer runs passed. The copy of the 0.36 store retained all three reading and listening rows after integrity checks and two reopens. Bookmark and annotation recovery used synthetic data.
- Independent builds matched all 167 classic and 164 default objects and each signed and unsigned IPA. For each configuration both app identifiers carry the same executable. Only the validation app includes the R1 books. Both configurations include the guide and pinned fonts.
- The legacy linker can fail during linking and emits SDK stub warnings. The builder retries linker crashes and disables Objective-C category merging in the classic target to keep method ordering reproducible. The final classic binary has the expected deployment load command and no weak external imports.
- The classic validation bundle launches the R1 suite from its Home Screen icon. The device does not offer a remote developer launch service. Collect the fresh report before claiming runtime success. Retain the validation app until its report is collected.
- Outstanding release checks include ordinary-app backup and upgrade, two paused launches, physical audio and navigation, idle progress, VoiceOver, rotation, memory pressure and a live trusted catalog. The [0.36 evidence](tests/evidence/0.36-device-results.json) is historical.

A separate Cordova storage adapter and its four host tests are preparatory Android work. They do not update a live Android library. Native publication locations, study tools, asset extraction, font import, CSS editing, synchronization, remote playback, facing pages, parallel reading and the remaining Android and usability work continue in the implementation plan.
