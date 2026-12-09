# Full-native release verification

Host/build and device results are separate gates. The installed 0.14 candidate passed the automated device suites and actual store migration documented in the [0.14 device report](MILESTONE-0.14-DEVICE.md). Manual and extended acceptance remain incomplete; the historical 0.13 reports do not certify new code. The [0.15 authentication milestone](MILESTONE-0.15.md) uses a separate validation bundle and records its own offline native checks. Build that package using build.py --validation-bundle in a dedicated directory; its fixed ID is local.dev.minstreltext.validation. Confirm that bundle is absent before installing it and remove only that temporary test bundle after retaining its reports.

## Host regression and packaging

From the repository root:

```sh
CFLAGS='-O2 -Wall -Wextra -Werror' \
  python3 tools/ios8/full-native/tests/run-host.py \
  --build /path/to/dedicated-output --repro
```

- Require all eleven native C suites and both offline OPDS Python tests to pass. C coverage includes listening policy, SMIL, source search, package structure, persistent bookmark/annotation SQL, rendered-find bounds, audiobook time bounds, catalog fields, OPDS policy/publication, comic ordering/image limits and ABZ playlists/path/order/budgets.
- Use Python 3.7+, a host C99 compiler, and host libxml2 and SQLite development headers/libraries. The runner uses local pkg-config metadata. Nonstandard paths can be supplied through `CC`, `CPPFLAGS`, `CFLAGS`, `LDFLAGS` and `SQLITE_FLAGS`; the last accepts both include and link flags. Do not mix the full Apple SDK include tree into a host C build.
- The builder replaces its stage, so choose a dedicated output directory. It requires the ARMv7 toolchain, iPhoneOS SDK, signer, and clean pinned DTCoreText 1.6.27 / DTFoundation 1.7.5 checkouts. Use `--refs DIR`, `--sdk`, `--toolchain` or `--signer` for alternative locations.
- `--repro` compares every object and both signed and unsigned IPAs across two fresh staging paths. Record the exact source commit, bundle version, candidate path/size/SHA-256 and complete test/build result. Compilation does not execute UIKit, Foundation or AVFoundation device assertions.

## Dedicated native fixtures

Back up app Documents, reading database files and preferences before installing a development candidate or exercising schema migration. Keep ordinary user data separate from generated fixtures. Record candidate digest, device/OS, fixture version, run ID and the fresh report for every native gate.

| Area | Fixture and launch | Result |
|---|---|---|
| Search, bookmarks, notes/highlights and reader integration | Run `python3 tools/ios8/full-native/tests/make-reader-fixture.py OUTPUT/Minstrel-reader-fixture.epub --source-epub /path/to/known-moby-dick.epub` from the repository root. The source must contain `epub/Audio/000-opening.m4a`. Copy both generated EPUBs, `Minstrel-reader-fixture.epub` and `Minstrel-timed-plain-fixture.epub`, to app Documents, then launch `--verify-native-reader-ui`. | `Documents/native-reader-ui-result.plist`; requires the new search/bookmark/annotation assertions and its offline OPDS subreport to pass. |
| Native OPDS parser/transfer logic | Included in the reader UI launch through `RBOPDSNativeValidation()`. Uses local synthetic responses/files and an isolated transfer directory. | The reader report's `opds` dictionary must have `ok=true`. No live catalog request is made by this fixture. |
| CBZ | Generate fixtures with `tests/make-comic-fixtures.py OUTPUT`, copy all four `Minstrel-comic-*.cbz` files to app Documents, launch `--verify-native-comics`. | `Documents/native-comic-result.plist`; includes model and presented-controller checks, isolated defaults and a bounded UI timeout. |
| ABZ | Generate fixtures with `tests/make-abz-fixtures.py --output OUTPUT`, copy all five `Minstrel-abz-*.abz` files to app Documents, launch `--verify-native-abz`. | `Documents/native-abz-result.plist`; checks ordering, selected extraction, lease lifetime, identity, cancellation and cleanup. |

CBZ and ABZ launches skip ordinary EPUB startup and the user's reading store. Missing fixtures are failures. Inspect report timestamps/run IDs to avoid treating an older report as a new pass. Run the existing P0, content, SMIL, listening, appearance, storage and lifecycle gates on the new candidate as described in their guides, including both EPUB playback backends.

## Physical acceptance on iPad mini 1 (iPad2,6), iOS 8.4.1

Fresh 0.14 automated evidence and normal-launch results are in the [0.14 device report](MILESTONE-0.14-DEVICE.md). The checklist below describes broader manual/extended acceptance; a programmatic assertion is not a substitute for its remaining physical observations.

- [ ] Cold launch and reopen a real EPUB. Confirm paused reading/listening anchors and per-book appearance across process restart and a second device reboot. Exercise brightness through actual background/foreground transitions.
- [ ] Search within a chapter and across the book, including repeated accented text, cancellation, a no-result query and a book exceeding the scan budget. Verify the selected occurrence after reflow, bookmark/relaunch navigation and clear partial-result feedback.
- [ ] Select text, add/edit/delete a highlight or note, navigate to it, and verify both main-page and selectable-text highlights. Exercise small caps, font/width changes, dictionary-unavailable behavior, export completion/cancel, and delayed note navigation superseded by a newer manual action.
- [ ] Open local MP3/M4B and real ABZ audio formats. Seek, change speed, pause, reopen and confirm source-time resume. Leave during metadata loading/extraction, background the app, remove headphones and trigger an interruption. Verify cleanup and that EPUB positions remain unchanged while audiobook playback owns the session.
- [ ] Open representative CBZs, change pages rapidly, use the page picker, pinch/pan/double-tap and rotate. Check corrupted/oversized-image feedback, prior-page preservation, independent resume after restart and sustained memory use.
- [ ] With an explicitly selected catalog, exercise OPDS navigation, pagination and live EPUB/MP3/M4B acquisition. Test Stop during transfer/finalization, background cancellation, existing-name collisions, low storage, interrupted transport, invalid content and successful library refresh. Confirm no partial file becomes a local publication.
- [ ] Run sustained synchronized EPUB playback across chapter boundaries, lock/unlock, physical accessory controls and real interruptions. Record audible discontinuities, source-time drift and foreground/background behavior for both backends.
- [ ] Exercise VoiceOver speech/gestures, selector focus, audio-slider adjustment, touch targets, share-sheet presentation and physical rotation. Inspect a representative publication corpus for clipped text, missing images, table layout, script direction and annotation/narration highlight alignment.
- [x] Verify the backed-up pre-0.14 ordinary store migrates to schema 5 without losing the three original position rows; verify SQLite integrity and a second ordinary process launch. Bookmark/annotation persistence checks passed in the isolated model suite.
- [ ] Exercise full backup restoration and retain fresh manual observations with the candidate.

The [0.16 position-model milestone](MILESTONE-0.16.md) adds a twelfth portable C suite and 25 native model checks plus the actual rendered-sentence assertion in the native reader UI suite. These are isolated validation-bundle results, not live position synchronization.

The [0.21 live acceptance](MILESTONE-0.21.md) records the first full trusted authenticated read-aloud acquisition and position/conflict round trip on the actual iPad, with eleven passing live assertions plus independent server/database and downloaded-byte readback. This is a separate synthetic-fixture validation gate, not a release acceptance of the ordinary reader UI.

## 0.22 production reader controls

The [0.22 milestone](MILESTONE-0.22.md) adds manual reader-facing pull/publish, exact sentence preview and store-first independent anchor application. The physical iPad passed 77/77 top-level assertions, including all 20 new reader UI checks, and all existing nested suites. The synthetic remote envelopes exercise the real native reader and SQLite commits, not live API requests through these controls. The 0.21 transport acceptance is separate. Real-account use through production controls, actual secure session persistence and extended/manual acceptance remain pending. The ordinary 0.14 database was byte-identical.
