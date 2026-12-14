# Full-native release verification

For 0.39.1 build 41, verify both iOS 6.1.3 packages with `python3 -B tests/verify-ios6-delivery.py READER.ipa CHECKS.ipa` from `tools/ios8/full-native`. Keep separate reader and Checks installation records. The remainder of this paragraph describes prior releases. Host/build and device results are separate gates. The 0.14 installed baseline passed the automated device suites and actual store migration documented in the [0.14 device report](MILESTONE-0.14-DEVICE.md). Manual and extended acceptance remain incomplete; the historical 0.13 reports do not certify new code. The [0.15 authentication milestone](MILESTONE-0.15.md) uses a separate validation bundle and records its own offline native checks. Build that package using build.py --validation-bundle in a dedicated directory; its fixed ID is local.dev.minstreltext.validation. Confirm that bundle is absent before installing it and remove only that temporary test bundle after retaining its reports.

## Host regression and packaging

From the repository root:

```sh
CFLAGS='-O2 -Wall -Wextra -Werror' \
  python3 tools/ios8/full-native/tests/run-host.py \
  --build /path/to/dedicated-output --repro
```

- Run the USB transport, launcher, manifest, client, observation and timer tests with mocked iOS services on the host. Run every native C suite registered in `tests/run-host.py`, two offline OPDS tests, seven EPUB profile groups, six localization tests, four reliability fixture tests, four guide tests, sixteen online report and launcher tests, the USB and timer tests and the synthetic SQLite recovery check. The new C coverage includes shared package inspection, progress, cache recovery and classic Base64 decoding. C coverage includes listening policy, SMIL, source search, package structure, persistent bookmark/annotation SQL, rendered-find bounds, audiobook time bounds, catalog fields, OPDS policy/publication, Storyteller position/locator rules, comic ordering/image limits and ABZ playlists/path/order/budgets.
- Use Python 3.10+ for the host tests, a host C99 compiler, and host libxml2 and SQLite development headers/libraries. The runner uses local pkg-config metadata. Nonstandard paths can be supplied through `CC`, `CPPFLAGS`, `CFLAGS`, `LDFLAGS` and `SQLITE_FLAGS`; the last accepts both include and link flags. Do not mix the full Apple SDK include tree into a host C build.
- The builder replaces its stage, so choose a dedicated output directory. It requires the ARMv7 toolchain, iPhoneOS SDK, signer, and clean pinned DTCoreText 1.6.27 / DTFoundation 1.7.5 checkouts. Use `--refs DIR`, `--sdk`, `--toolchain` or `--signer` for alternative locations.
- `--repro` compares every object and both signed and unsigned IPAs across two fresh staging paths. Record the exact source commit, bundle version, candidate path/size/SHA-256 and complete test/build result. Compilation does not execute UIKit, Foundation or AVFoundation device assertions.

## 0.39.1 remote validation

Follow [Remote validation](REMOTE-VALIDATION.md) for the isolated build. Verify that two warm requests use distinct request IDs in the same live session. Each cold test must change sessions. Require a real foreground transition for the background cases. Review every screenshot separately. Preserve unavailable, manual, external and unsupported entries in the result. Record how long a remote EPUB takes to display the first readable page, then check forward and backward navigation, offline saving, and recovery after interruption. Check the completed file against its source. Use the [build 39 results](MILESTONE-0.38.md) and [device evidence](tests/evidence/0.38-device-results.json) only for historical comparison.

For **catalog-synthetic**, verify that the Storyteller shortcut calls its target before and after the library has appeared, and after sorting. In **library-observation**, confirm the direct Storyteller button alongside Sources and Refresh. Inspect both playback themes, the separate caption view, the image description and the table headings. Synthetic tests must keep the reading action available during verification of a previous download.

### Check a local read-along without a device

From `tools/ios8/full-native` on Linux, set `EPUB` to an authorized local file and `OUT` to a private build directory. This optional integration test uses the same range directory parser and MiniZip as the app. It verifies every member, including CRC and exact size, using anonymous temporary archives. Its output contains only counts and sizes.

```sh
mini=../../../cordova/src_plugins/readbeyond-plugin-unzipper/src/ios/MiniZip
clang -std=c99 -D_GNU_SOURCE -D_FILE_OFFSET_BITS=64 -O1 -g \
  -fsanitize=address,undefined -fno-omit-frame-pointer -I. -I"$mini" \
  tests/verify-online-subsets.c RBRemoteZIP.c "$mini/ioapi.c" "$mini/unzip.c" \
  -lz -o "$OUT/subsets"
UBSAN_OPTIONS=halt_on_error=1 "$OUT/subsets" "$EPUB"
```

This checks local file correctness. Measure network latency, bandwidth, silent playback preparation and actual cache use separately with the [optional Wi-Fi checks](REMOTE-VALIDATION.md#optional-wi-fi-checks-on-dev).

## 0.37 import, reading and recovery checks

Run the [ordinary and validation builds](SOURCE-PACKAGE.md) separately for each platform. Record the deployment load command and Info.plist version, check both IPAs with the ZIP reader and verify that only Minstrel Checks contains the R1 folder. Keep the two device results separate.

1. Follow [Verified reader data update](READER-DATA-UPDATE.md) before an ordinary-reader upgrade. Capture the complete durable-data roots—Documents, Application Support, Preferences and MinstrelTransfers—with all database sidecars. The catalog database also stores explicit completion and the most recent linear anchor. Rehearse restoration on independent host copies with `reader_restore.py --require-reading-store`; it invokes the native schema-5 recovery checks without SQLite-opening the original snapshot. This is a durable app-data backup, not a whole-device or Keychain backup.
2. Follow [the eight EPUB checks](R1-FIXTURES.md). Verify early rejection and recovery after a late CRC failure. Check idle measurement with an unequal-length book and repeat after backgrounding, a memory warning, rotation and a font change. Keep section-only progress until every linear length is known. Ensure listening with Follow on or off leaves the manual place unchanged.
3. Regenerate catalog fixtures with `python3 -B tools/ios8/full-native/tests/make-catalog-fixtures.py NEW_DIRECTORY`. Transfer that fresh set to the isolated app before `--verify-native-catalog`. Older inputs lack the new compatibility and relocation cases. For the classic Home Screen launch, use the mode file described in the fixture guide with the value `verify-native-catalog`.
4. Check text pages, day and night controls, VoiceOver reading order, large book text, note export and cancellation, offline help, rotation and continuous scrolling. On iOS 6 test real headset play, pause and skip events with AVAudioPlayer. On iOS 8 repeat the engine and fallback tests. Check a trusted HTTPS catalog and a failure on an unsupported TLS server. Retain the original trust settings.
5. On a backed-up test library verify a cold launch, a second paused launch, a move of the original file, cache-only eviction and a return to the saved manual place. Compare reading, listening, bookmarks, notes, highlights, settings and explicit completion. Record any missing fixture types before signing off.

## Dedicated native fixtures

Back up app Documents, reading database files and preferences before installing a development candidate or exercising schema migration. Keep ordinary user data separate from generated fixtures. Record candidate digest, device/OS, fixture version, run ID and the fresh report for every native gate.

| Area | Fixture and launch | Result |
|---|---|---|
| Search, bookmarks, notes/highlights and reader integration | Run `python3 tools/ios8/full-native/tests/make-reader-fixture.py OUTPUT/Minstrel-reader-fixture.epub --source-epub /path/to/known-moby-dick.epub` from the repository root. The source must contain `epub/Audio/000-opening.m4a`. Copy both generated EPUBs, `Minstrel-reader-fixture.epub` and `Minstrel-timed-plain-fixture.epub`, to app Documents, then launch `--verify-native-reader-ui`. | `Documents/native-reader-ui-result.plist`; require the complete top-level reader suite and all nested component reports to pass. Earlier partial runs or component passes alone are insufficient. |
| Read-along captions | The reader launch invokes `RBValidateCaptionsView()`: 26 checks for exact Unicode, cue identity, native selectable/noneditable text, unchanged-cue selection/scroll preservation, changed-cue cleanup, long-text scrolling, readable bounds, themes, type refresh, smaller-font scroll bounds, explicit status states and hidden-view cleanup. | `captionsView.ok=true` and every check true. Retain `fontReflowDetails` for actual font/content/offset geometry. These component checks do not prove controller position invariants, physical gestures, dictionary availability or VoiceOver speech. |
| Secondary UI | The same launch invokes `RBValidateSecondaryUI()`: 11 checks covering actual search-field/scope separation, library geometry, sort/search callbacks, distinct progress, Sources anchoring, note input bounds/Unicode, save outcomes, cancellation state and large-font keyboard layout. | `secondaryUI.ok=true` and every check true. Uses in-memory fixtures and the real control/delegate methods with presentation intercepted; it does not prove live catalog loading, actual keyboard gestures, persistence or the complete discard-confirmation interaction. |
| Native OPDS parser/transfer logic | Included in the reader UI launch through `RBOPDSNativeValidation()`. Uses local synthetic responses/files and an isolated transfer directory. | The reader report's `opds` dictionary must have `ok=true`. No live catalog request is made by this fixture. |
| CBZ | Generate fixtures with `tests/make-comic-fixtures.py OUTPUT`, copy all four `Minstrel-comic-*.cbz` files to app Documents, launch `--verify-native-comics`. | `Documents/native-comic-result.plist`; includes model and presented-controller checks, isolated defaults and a bounded UI timeout. |
| ABZ | Generate fixtures with `tests/make-abz-fixtures.py --output OUTPUT`, copy all five `Minstrel-abz-*.abz` files to app Documents, launch `--verify-native-abz`. | `Documents/native-abz-result.plist`; checks ordering, selected extraction, lease lifetime, identity, cancellation and cleanup. |

CBZ and ABZ launches skip ordinary EPUB startup and the user's reading store. Missing fixtures are failures. Inspect report timestamps/run IDs to avoid treating an older report as a new pass. Run the existing P0, content, SMIL, listening, appearance, storage and lifecycle gates on the new candidate as described in their guides, including both EPUB playback backends.

## Screenshots and rendered-page evidence

Use system-level iOS screenshots for visual acceptance of the rendered page. Keep in-app captures as layout diagnostics. A UIKit snapshot can omit tiled text. Retain the system screenshot with the candidate, device, OS, orientation, dimensions and named reader state.

On iOS 6.1.3, the paged reader draws one visible area on the main thread. The reader suite checks the size, hierarchy, current text layout and hit-testing behavior of the surface at the first, middle and last pages, including after reflow. Continuous reading must release the surface. For the final page observation, repeat the rapid jump and inspect all four lines of paragraph 60. The original issue could remove text at the 8192-point tile boundary even after the geometry checks passed. Check the actual screenshot after returning to the final page.

For 0.25, inspect the actual page, native selection/menu, Contents, Reading tools, appearance, library, note editor, playback and caption states. Check both page and caption text, clipping, target separation, icon legibility, selection handles and long-caption scrolling. A component's passing frame assertions do not establish the final visible composition.

## Physical acceptance on iPad mini 1 (iPad2,6), iOS 8.4.1

Historical 0.14 automated evidence and normal-launch results are in the [0.14 device report](MILESTONE-0.14-DEVICE.md). The checklist below requires fresh candidate-specific manual/extended acceptance; a programmatic assertion is not a substitute for its remaining physical observations.

- [ ] Cold launch and reopen a real EPUB. Confirm paused reading/listening anchors and per-book appearance across process restart and a second device reboot. Exercise brightness through actual background/foreground transitions.
- [ ] Search within a chapter and across the book, including repeated accented text, cancellation, a no-result query and a book exceeding the scan budget. Verify the selected occurrence after reflow, bookmark/relaunch navigation and clear partial-result feedback.
- [ ] Tap ordinary page text and confirm no seek, autoplay or redundant popup. Long press a word, drag the handles, and exercise Copy, Define, Highlight and explicit Listen from here on a timed passage. Add/edit/delete a highlight or note, navigate to it, and verify both main-page and selectable-text highlights. Exercise small caps, font/width changes, dictionary-unavailable behavior, export completion/cancel, and delayed note navigation superseded by a newer manual action.
- [ ] Enable read-along captions for a prerecorded synchronized EPUB and compare the displayed fragment with its verified logical text. Confirm switching modes does not start/seek audio or overwrite the saved reading location, including when listening is in a different chapter. Pause to select/copy/define, scroll a long passage, reduce the font near its end, test loading/unavailable text and return to the same book page. Audio-only books must not imply a generated transcript.
- [ ] Confirm Contents contains publication sections, More / Reading tools contains reader utilities, and Library → Sources opens the requested media/catalog workflow. Exercise back 15 and forward 30 seconds, the timeline, speed, Reading place, Resume audio and Follow pages as separate actions.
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

## 0.25 UI/UX candidate evidence

The [0.25 milestone](MILESTONE-0.25.md) is the source for final candidate hashes, fresh complete-suite reports, system screenshots and any ordinary-app deployment. The 26 caption and 11 secondary-UI component checks above are new nested gates, separate from the reader's controller-level caption/position checks and the transport controls suite. A report that stops on a later failure remains a failed overall run even when those components passed. Do not carry historical device passes forward to the new binary.

The new caption checks cover verified prerecorded EPUB fragments only. They neither certify a TTS engine nor infer transcript or word-timing support for standalone audio. Keep the remaining manual, background/endurance, DRM/publication compatibility, platform and development-signing limitations visible in the [roadmap](ROADMAP.md).

## 0.27 compact reader chrome evidence

The [0.27 milestone](MILESTONE-0.27.md) removes the 44-point page-footer row at widths of 600 points and above. Page navigation moves to 44 × 44 point side-margin targets; the page counter moves beside chapter context in the header. A 48-point minimum horizontal inset keeps the controls outside the text column. Widths below 600 points retain the footer as a fallback. The header is 52 points high rather than 56, recovering 48 vertical points in the measured iPad reader viewport without shrinking the page-navigation targets.

The fresh reader report records `timedReaderLayout` and `textReaderLayout` at 320, 768 and 1024 points. Require `pageNavigationOK=true` for every viewport, `pageFooterHeight=0` at 768 and 1024, and `pageFooterHeight=44` at 320. The appearance suite must also pass `fullscreenHidesChromeAndExpandsPage`, `fullscreenExitAndAnchor` and `fullscreenExitRestoresLayout`. System screenshots from the selection and captions preview runs are separate observation-only captures; inspect them for actual visible composition rather than relying on Core Text hierarchy snapshots. The [sanitized 0.27 evidence](tests/evidence/0.27-device-results.json) binds these results to the ordinary/validation executable and device run IDs.

## 0.28 compact playback dock

The 0.28 reader defaults to a 52-point one-row dock at widths of 700 points and above. It must expose Play/Pause, back 15 seconds, the source-time slider, forward 30 seconds, playback speed and More, each with a 44-point target. More expands a 44-point secondary row containing Sleep, Reading place, Resume audio and Follow pages; expanded height is 104 points. Below 700 points, the existing 132-point three-row layout remains.

Run `RBValidatePlaybackControls()` on the target device and require the new checks `compactDockHidesSecondaryActionsAccessibly`, `expandedDockRestoresSecondaryActions`, `compactDockReclaimsVerticalSpace`, `voiceOverFollowsVisualControlOrder`, and `expandControlTogglesSecondaryActions` to pass alongside the existing slider, callback, timer, speed and glyph-hit tests. Inspect `layoutDetails` at widths 320, 375, 699, 700, 768 and 1024 for non-overlapping 44-point targets inside the dock. Verify that the More sleep indicator appears while a timer is active and that its accessibility value retains the timer status.

Then use a real timed EPUB on the ordinary app. Expand and collapse while narration is paused and while it is playing; confirm the source clock and listening anchor do not change, the reader returns to the same semantic text anchor, and the 0.27 narrow layout is unchanged. Exercise the Sleep, Reading place, Resume audio and Follow pages actions from the expanded panel. Test VoiceOver traversal in both states and physical taps in portrait and landscape. The 0.28 device control checks passed; the added reader UI and appearance assertions exercised the real More target while paused and playing. Manual touch and VoiceOver remain pending. Run both P0 and listening gates on both backends. Retain any failed attempt as well as a passing retry; the first 0.28 listening-engine run crashed before its foreground checks and the retry passed, with root cause unresolved. See the [0.28 milestone](MILESTONE-0.28.md) for precise acceptance limits.

## 0.29 cold audio queue stability

Require zero queued file commands during cold open and paused seek; explicit Play must prime the queue and preserve source position. Execute the backend controls (including 24 cold paused seeks), AAC, sustained PCM and delayed-handoff modes. Retain the cold-start latency, sample comparison and failed attempts. Run fresh P0/listening on both backends and reader/appearance checks on the final identical validation executable. Preserve ordinary database rows across in-place installation and two normal paused launches. See [0.29 milestone](MILESTONE-0.29.md) for precise acceptance limits.

## 0.30 reader visual polish candidate

Verify complete page-map line/text coverage, each page's glyph ink within its clip band, and no neighboring line ink inside that band. Check actual top/bottom masks, single-inset text width, selection scope and preserved positions on first, middle and last pages at default and enlarged typography. Retain real system screenshots, not only drawViewHierarchy captures, which omit tiled glyphs on iOS 8. Validate wrapped menu titles/details and accessory separation at compact and tablet widths. Recheck reader, appearance, catalog and focused EPUB P0/listening gates on both backends. See [MILESTONE-0.30.md](MILESTONE-0.30.md) for passed gates and the pending ordinary upgrade.

## 0.31 paragraph pagination and table detail

Build the isolated validation bundle with build.py --validation-bundle and push the generated reader fixture to Documents. If the iOS 8 DVT launch service is unavailable, launch **Minstrel Checks** normally from SpringBoard; a validation-bundle launch without arguments starts the reader UI acceptance suite. Poll native-reader-ui-progress.plist and native-reader-ui-result.plist through House Arrest. Require all top-level and nested reader assertions, including the widow/orphan-safe page-boundary details and the dedicated table-card layout/accessibility check. The ordinary Minstrel Text bundle does not auto-run tests. Do not upgrade it until the final report passes.

The final 0.31 reader suite passed after a manual Home-screen launch. The ordinary app was upgraded in place and verified through fresh startup reports and distinct process IDs despite DTX launch-reporting errors. Both test apps were removed. See the 0.31 milestone and sanitized evidence for the fresh scope; do not carry forward older independent playback/catalog/appearance results as new tests.

## 0.32 toggle, full-screen and continuous reading

Verify shared on/off styles and selected traits for Follow pages, More, captions and full screen. Full-screen entry must be visible and accessible in the normal toolbar; exit must remain visible and accessible in full screen. Continuous reading is a per-book option in More and Appearance > Display. It enables vertical scrolling, scroll indicator, full-section selection scope, previous/next screen navigation, section-boundary navigation and saved visible anchors. Toggling back to paged mode must restore the same text anchor without moving the independent listening position or autoplaying. The final validation build additionally exercises the settings switches' actual option updates; rerun Minstrel Checks after force-closing the prior validation process if DVT cannot launch it. See MILESTONE-0.32.md and tests/evidence/0.32-device-results.json.

## 0.33 dock and adjacent-section continuation

Confirm actual night-theme More rendering, compact Follow states and 44-point targets. Verify inactivity collapse and its busy, gesture, scrub, selection, modal and VoiceOver exclusions. In continuous reading cross a forward and reverse section boundary in both untimed and timed fixtures, including a short section. Check visual continuity, active chapter promotion, separate listening anchor and clock, no surprise playback, persistence and toggling back to paged mode. Verify the mirrored screen-step controls. The new reader and control assertions require a fresh device run. The final 0.33 reader, appearance and four focused playback gates passed. A controlled restart, developer disk image remount and dismissal of the system sign-in prompt resolved the launch blocker. The ordinary app was upgraded in place; two paused launches and cleanup passed with all stored rows retained. See MILESTONE-0.33.md and the sanitized evidence for the fresh scope and remaining manual/extended gates.

## 0.34 inset chrome

Validate the rendered top and bottom controls, not just their full-size hit rectangles. Explicit state backgrounds must leave clearance, preserve 44-point targets, distinguish toggles without a bright fill and retain disabled labels. Inspect a genuine system screenshot with the night-mode expanded-dock preview. Verify slider thumb, sleep indicator and reduced cue overlay; repeat reader and appearance suites, with focused playback and ordinary deployment separately gated. For the final 0.34 build, all four focused gates passed and the ordinary app was upgraded in place. Two paused normal launches and cleanup passed with all stored rows retained. See MILESTONE-0.34.md.


## 0.36 simplified playback dock and reading/listening intent

Remove the playback More drawer and the Reading place / Resume audio actions. Keep the separate top-toolbar Reading tools menu. The dock exposes Play/Pause, back 15, source-time slider, forward 30, speed, Sleep and Follow. Verify 48-point layout at widths >=700 and 88-point two-row layout below 700, with non-overlapping 44-point targets at 320, 375, 699, 700, 768 and 1024. Verify VoiceOver order, timer title/value, selected Follow state, no hidden legacy controls, and theme styling.

Follow Off must restore the previously saved manual reading chapter/anchor without pausing, seeking or changing the independent listening anchor. Follow On reveals the listening position without autoplay. Play while Follow On starts/resumes audio and follows it; Play while Follow Off leaves the manual reading page in place. Manual scroll/page navigation automatically disables Follow and records the new reading anchor. Check the same behavior across chapter boundaries, captions, process restart, and timed/untimed EPUBs. Keep Sleep countdown, section-end stopping and automatic rewind unchanged.

Run `RBValidatePlaybackControls`, the reader UI, appearance, P0 and listening suites on both audio backends. Preserve all prior independent reading/listening positions. Physical touch, VoiceOver speech/gestures, and accessory controls require separate manual verification.

## 0.40 development increment — online preparation and caption compatibility

`RBOnlineCachePolicy.c/.h` orders up to three neighboring chapters by the last navigation direction, with current narration first. `cancelWarmup` invalidates queued speculative work after a memory warning while an active bounded fetch can finish. The isolated fixture confirms that later chapter and narration requests do not start after cancellation.

Text coalescing retains separate limits: 2 MiB compressed XHTML, six text runs and 24 MiB expanded text. Catalog preview indexing additionally requires at most 12 MiB combined expanded structure and text. Eligible previews cache the first chapter and can be adopted while preparation is in flight. Books outside these limits do not have a guaranteed prepared catalog index. The regression fixture contains twelve compressed chapters totaling more than 2 MiB expanded, interleaved with twelve CSS records. It completes unattended preview preparation before foreground adoption, uses three bounded requests, fetches no narration, and renders from cache. This catches the erroneous 2 MiB expanded-text gate and the foreground-adoption shortcut that previously hid background-budget failures.

### iOS 6 caption word joiner

The reported square immediately before an em dash corresponds to U+2060 WORD JOINER in the source XHTML. The iOS 6 caption presentation maps only that character to U+FEFF, its legacy zero-width no-break equivalent; the verified logical text, cue identity and UTF-16 offsets stay intact. Persian U+200C, emoji U+200D, paragraph breaks, combining marks and soft hyphens remain unchanged. The ordinary EPUB, SMIL and font files are not rewritten. Unicode defines the same no-break effect for both characters in [UAX #14](https://www.unicode.org/reports/tr14/#WJ).

Physical iPad native UITextView measurements at 32 points reproduced a 32-point advance for raw U+2060 in Libron, Georgia and Palatino; Helvetica already produced zero. The compatibility presentation produced zero advance and the same line endpoint as text without the control in all four fonts. Source/offset preservation and same-cue selection after font/theme changes passed. This is native layout evidence, not a new screenshot or a manual gesture/VoiceOver test.

### Tested retry candidate

The two development IPAs still advertise 0.39.1/build 41. Identify this candidate by its digest:

| Bundle | Candidate | SHA-256 |
| --- | --- | --- |
| Ordinary reader | `minstrel-040-caption-reader-r2/MinstrelText.ipa` | `29853234659dcf890e509934eab5b4a6d827c20180de2fb1c27d1ba2ddea5e0f` |
| Isolated Checks | `minstrel-040-caption-checks-r2/MinstrelText.ipa` | `0a5ab95209349e8889c55f6c160a7b76f36a39592ee7adfa61cd4008456b952f` |

On 13 December 2026 the full Linux host runner passed 24 native C suites and 111 Python tests with warnings as errors, including the synthetic schema-5 restoration. Both ARMv7/iOS 6.1 bundles built and reproduced byte for byte across fresh staging paths (201 reader and 203 Checks objects, including both signed and unsigned IPAs); the delivery verifier passed. On the iPad2,6/iOS 6.1.3, this exact Checks candidate passed reader and reliability, including all seven word-joiner checks, compact foreground adoption, expanded background preview, and queued-warmup cancellation. See the sanitized [retry evidence](tests/evidence/0.40-caption-retry.json) for exact scope.

The fresh synthetic HTTPS run passed on that same candidate: 84,094,247 bytes were written, fsynced, re-read and SHA-256 verified; 21 transfer requests, zero retries, adaptive sampling of one/two/three lanes and one selected lane. Transfer throughput was 35.17 Mbps; the subsequent independent disk reread took 3.183 seconds and is not included in that rate. Native worker first-section render took 3.305 seconds cold and 0.117 seconds from a prepared preview. These timings do not measure visible UIKit presentation or live Moby Dick performance. The temporary server reported five TLS connections, 27 reused requests and zero injected faults, then exited. This run does not accept interrupted-transfer recovery.

Earlier candidates passed synthetic catalog, appearance, SMIL and plain EPUB suites and supplied the opening/final-page screenshots. Those observations are historical, not new screenshot evidence for the caption candidate. Earlier native Windows results were 14 C suites and 100 Python cases run: 99 passed and one skipped. Eleven additional Python cases lacked Windows libxml2 development headers and passed on Linux.

The initial unsigned caption retry did not have persistent Keychain access; this historical result was superseded by the verified local app-only Keychain signing described below. The prior system-trust health probe passed; the fresh synthetic endpoint also used the existing trusted TLS setup without trust changes. At this caption-retry stage, the ordinary reader had not yet been upgraded; its subsequent local-Keychain in-place update and preservation evidence are recorded below. Live-book acceptance and other unchecked 0.40 workstreams remain separate gates.

## 0.40 Keychain diagnosis — 14 December 2026

See [KEYCHAIN-RECOVERY.md](KEYCHAIN-RECOVERY.md) and [sanitized evidence](tests/evidence/0.40-keychain-diagnosis.json). This separately built candidate from the committed caption-update baseline passed 24 host C suites, 220 Python cases, ARMv7/iOS 6 delivery verification and the isolated reader suite. Four synthetic Keychain accessibility configurations failed with -25308 despite foreground state and successful protected-file readback. The Security service emitted missing-entitlement markers during the reader suite. The device has zero installed provisioning profiles. The retry/recovery change is tested. This section records the pre-fix diagnostic only; the later local-device Keychain acceptance and ordinary-reader deployment supersede its signing blocker. No ordinary reader was installed at this diagnostic stage and the unrelated cache work is excluded.

## 0.40 local-device Keychain acceptance

The existing jailbroken iPad accepts the opt-in app-only local identity. The isolated reader passed with persistent Keychain available, and the cold seed/restore pair verified a synthetic session across distinct processes and confirmed its deletion. The host runner passed 24 C suites and 235 Python cases. Both local IPA bundles passed delivery verification. Exact package digests and limitations: [0.40-local-keychain.json](tests/evidence/0.40-local-keychain.json). This is not Apple-provisioned signing; no real Storyteller session or other application data was accessed.

## 0.40 bounded online cache — 14 December 2026

The current cache-budget candidate passed 24 native C suites and 235 Python tests with warnings as errors. Both local-Keychain reader and Checks packages passed delivery verification and deterministic two-path builds (201 and 203 objects). On iPad2,6/iOS 6.1.3, the isolated Checks reader suite passed the adaptive 1/2/3-lane range fixture, 64 MiB/64-file materialized LRU eviction, active/current audio archive preservation, and queued-warmup cancellation. Audio prefetch is limited to two 64 MiB slots, reserves 128 MiB of free space, and accounts for measured range width and currently leased audio. Exact package digests and limits are in tests/evidence/0.40-cache-budget.json. The cache-budget reader IPA was subsequently installed in place after a fresh backup and host restore rehearsal. Normal startup rendered the existing book with zero audio activation; postlaunch review verified the only preference difference as a container-path relocation to the same EPUB bytes. See tests/evidence/0.40-cache-reader-update.json. A follow-up r3 build makes the range-summary accessor atomic across the reading and warmup queues. Both r3 packages reproduced (201 reader objects / 203 Checks objects), and the r3 Checks reader and reliability suites passed on device. The ordinary r3 follow-up is installed after a new six-file backup and independent two-database restoration (372 rows, two reopens). Postlaunch review passed, with only the saved publication path relocated to the current container. See tests/evidence/0.40-cache-r3-reader-update.json. Windows executed 222 Python cases (218 passed, four skipped), not 184; 11 libxml2-dependent and two offline OPDS cases were not covered by the Windows subset. The complete Linux suite passed. Cache limits are eviction targets with protected-resource exceptions; full saturation and aggregate concurrency stress remain pending. This is not full release acceptance.

## 0.40 pending-position journal — 14 December 2026

The full Linux host runner passed 25 native C suites and 236 Python cases with warnings as errors. Host process termination, uncommitted transaction rollback, capacity/no eviction, database-full failure and corrupt-row rejection were exercised. An isolated ARMv7 Checks package (205 native objects) passed the physical journal-seed / journal-restore pair in distinct processes using SQLite 3.7.13, plus the reader suite with Keychain available. See [sanitized evidence](tests/evidence/0.40-sync-journal.json). This verifies storage only; canonical digests, production wrapper, scheduler and transport integration are not yet implemented. No ordinary reader installation or personal account writes.
