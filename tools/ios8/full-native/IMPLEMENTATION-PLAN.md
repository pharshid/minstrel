# Minstrel Text implementation plan

**Implementation update for 0.37** • The [R1 candidate](MILESTONE-0.37.md) adds a dedicated iOS 6.1.3 build alongside the original iOS 8 target. See the milestone for completed work, device status and remaining acceptance checks. The estimates below record the original scope.

**Planning baseline** • 12 December 2026 • `ios8-modernization` • `7181e77` • Minstrel Text 0.36, build 36

This proposal covers the 27 items in the [original Minstrel checklist](../../../README.md#limitationsmissing-featurestodo-list). Work IDs below identify proposed increments. See the [0.36 milestone](MILESTONE-0.36.md) and its [recorded results](tests/evidence/0.36-device-results.json) for the starting point. Unchecked work is planned.

**First release candidate — 0.37.** Fix misleading reading progress, flag known EPUB incompatibilities before adding a download to the library, and demonstrate recovery of existing user data. Keep the 0.36 database format and playback semantics. Do not tie this release to Android, a new synchronization service or a new renderer.

**Target.** Keep native Objective-C, UIKit and DTCoreText on ARMv7, iOS 8.0 minimum, tested on iPad mini 1 with iOS 8.4.1. Use the existing library and reader as the starting point. Maintain offline use without an account. Develop Android renderer isolation, pagination and JavaScript modernization separately under [Cordova](../../../cordova/). Share fixtures, data formats and expected behavior across platforms.

## Delivery sequence

Each row is a separately testable increment that may span several builds. The dependency column determines when work can merge. Prototypes can start earlier. Effort is a rough engineering estimate including feature tests, in person-weeks. It assumes access to the build chain, representative books and devices. It excludes waiting for devices, signing changes, translations and external service access. Re-estimate after R1 and the prototypes.

| ID | Outcome | Requires | Lead | Effort |
|---|---|---|---|---:|
| R1 | Reliable imports, progress and recovery | 0.36 | Reader + QA | 3–5 |
| R2 | Publication model, portable locations and cache ownership | R1 | Reader | 5–9 |
| R3 | Search, vocabulary, annotations and sharing | R2 | Reader UI | 4–7 |
| R4 | Book details, asset collection and audio metadata | R2 | Library | 5–8 |
| R5 | Imported fonts and editable per-book CSS | R2 | Typography | 4–7 |
| R6 | Download manager, OPDS and live Storyteller acceptance | R1, R2 for edition binding | Networking | 6–10 |
| R7 | Remote audio playback | R1, R6 source contract | Audio | 5–9 |
| R8 | Personal server backup and synchronization | R2, R3, R6 | Sync | 7–12 |
| R9 | Fixed layout, facing pages and mixed publications | R2, early feasibility test | Rendering | 10–18 |
| R10 | Panels, multiple renditions and parallel reading | R2, R4, R9 for mixed layouts | Reader UI | 7–12 |
| R11 | Complete translation, help, usability and release acceptance | Start in R1, finish per release | Product + QA | 3–5 |
| A1 | Android upgrade, modular JS, isolated EPUB frame and pagination | Independent, shared R2 fixtures | Android | 10–18 |

**Capacity estimate.** Native and shared work totals 59–102 person-weeks. Android adds 10–18. Together they represent 69–120 person-weeks of engineering effort. Calendar duration depends on staffing and the results of the device experiments. They assume an existing personal file server with conditional updates and an agreed fixed-layout support profile. A new hosted service, arbitrary browser-level layout fidelity and complete Android feature parity would require separate estimates.

**Parallel work.** Start R1, the R11 accessibility and localization foundation, and A1 compatibility checks together. After R2, one team can ship R3–R5 while another takes R6–R8. Prototype R9 early and begin the R10 pane shell as soon as resource ownership is proven. Ship each passing increment independently. Preserve unsupported-format feedback while advanced layout work is underway.

### First six changes for 0.37

| Order | Change set | Acceptance evidence |
|---|---|---|
| 1 | Freeze regression inputs, automate the host runner, record the current device baseline and exercise restore on a copy. | A clean checkout runs the existing 12 C suites and two offline OPDS tests. Validate restored rows and a second paused launch. |
| 2 | Add failing tests for a one-section book, unequal sections, unsupported fixed layout, interrupted extraction and low storage. | Record the present failures and expected outcomes against the same fixtures. |
| 3 | Share package compatibility decisions across the catalog downloader and the reader. | For each fixture, import and open agree on known unsupported cases. Unknowns remain explicitly unverified. |
| 4 | Fix progress from manual anchors, separate supplementary sections and update accessibility labels. | First screen, mid-book, end, reopen, reflow and independent listening produce expected results. |
| 5 | Isolate archive staging, recover interrupted work and protect active resources. | Simulated space exhaustion or a late bad member leaves no partially published cache. |
| 6 | Correct the controls guides and run the 0.37 release checks. | A tester can find Search, Bookmarks, Notes and Online catalogs using only the corrected instructions. |

### Early feasibility decisions

Run these small experiments on separate branches while preparing R1. Record CPU, peak memory, cold/warm timing, device model and visible output for each. Only commit to a delivery date after the high-risk experiments.

- **Layout.** Compare an image-backed page, SVG page, absolutely positioned XHTML page and a two-page spread against reference screenshots. Include one SMIL-timed text region. If native composition cannot preserve geometry, prototype a separate fixed-layout surface or preprocessed page representation. Keep reflowable Core Text independent.
- **Two panes.** Open unequal bilingual chapters, flip, rotate and induce memory pressure with narration playing. Check whether both views fit on the mini. Fall back to switching retained locations when simultaneous display cannot fit.
- **Connectivity.** Verify supported server TLS, system media playback before a file is fully downloaded, seeking, background transfer lifecycle and sign-in persistence with the actual signing setup. Preserve session-only sign-in and foreground resume as fallbacks. Track any unverified capability explicitly.
- **Android.** Establish signing continuity, access to legacy files and settings, a supported WebView range and a working storage migration before choosing the app shell.

## Engineering rules shared by all increments

1. **Keep the two positions independent.** Follow Off returns to the manual location without seeking or pausing. Follow On reveals listening without starting it. Only explicit playback intent starts audio. New searches, previews, styles, downloads and synchronization must preserve that contract.
2. **Preserve user data.** [RBReadingStore.m](RBReadingStore.m) rejects schema versions above 5. Keep existing tables, book keys, timestamps and per-book preferences readable by 0.36. Use a separately versioned companion database for new locations, study records and sync history. Keep one authority for each field. Reconcile cross-store operations from an idempotent journal on restart. Test interruption after each write. Never treat missing data after downgrade as an instruction to delete remote records.
3. **Keep heavy work off the UI thread.** Preserve main-thread ownership of the existing store and playback commands. Use serial workers for parsing, hashing, metadata, thumbnails and search. Check publication, pane and request generation before applying results. Cancel superseded work. Count bytes with overflow-safe arithmetic on ARMv7.
4. **Control resource use.** Retain existing archive and decoder budgets until candidate measurements support changes. Keep caches disposable and user files separate. Suspend prefetch before evicting visible work. Always preserve active audio, saved notes and original books.
5. **Protect the user's choices.** Web queries, asset exports, uploads and remote playback require explicit user action or a previously enabled preference. Keep original publications immutable. Include no account data, private books or device backups in fixtures, logs or release packages.

## Native implementation backlog

### R1 — Reliable imports, progress and recovery

**Starting points** • [RBOPDSCatalog.m](RBOPDSCatalog.m), [RBTextAudit.m](RBTextAudit.m), [RBPackageProperties.h](RBPackageProperties.h), [RBLibraryCatalog.m](RBLibraryCatalog.m), [RBArchiveService.m](../native/RBArchiveService.m).

- [ ] Extract a shared package inspector with three results — supported within the declared profile, unsupported with a reason, or requires deeper inspection. Check container rootfiles, OPF version, manifest IDs, spine media types and references, package and item layout flags, and encryption declarations. Distinguish unsupported content from a corrupt file. A successful header check cannot guarantee every chapter will render.
- [ ] Apply it to direct file import, catalog downloads and open. Show a reason before an unsupported download enters the readable library. Preserve user-owned local files. When R9 adds support, change the capability table and its fixtures together.
- [ ] Replace the library formula based on section number. Sum the lengths of preceding linear sections plus the clamped manual text offset, divided by total comparable length. Initially use the same rendered UTF-16 coordinates as the stored anchor. Cache per edition and render profile. Move to source coordinates once R2 verifies the mapping. Exclude supplementary material, retain the last linear position and show section-only text while lengths are unknown. Reserve completion for reaching the actual end. Preserve elapsed-time listening progress.
- [ ] Keep the existing 20,000-entry, 256 MiB/member, 2 GiB/batch and 64 MiB free-reserve checks. Account for staging plus retained files. Stage a complete cache generation, verify lengths and CRCs, then switch its completion record. Reclaim failed and orphaned generations safely on restart. Preserve the active cache and audio when a new batch fails.
- [ ] Correct [Find](FULL-TEXT-SEARCH.md), [Bookmarks](BOOKMARKS.md), [Annotations](ANNOTATIONS.md) and [OPDS](NATIVE-OPDS.md) instructions. Reader utilities live under **More → Reading tools**. Catalogs live under **Library → Sources → Online catalogs**.

**Pass when** a one-section book starts below 100%, unequal-length chapters give proportionate progress, narration alone leaves reading unchanged, and an interrupted upgrade restores all prior state. Include unsupported downloads and a full-disk failure after the first successful archive member.

### R2 — Publication model, portable locations and cache ownership

**Starting points** • [RBTextAudit.m](RBTextAudit.m), [RBBookIdentity.m](RBBookIdentity.m), [RBReadingPositionCoordinator.m](RBReadingPositionCoordinator.m), [RBAnnotationPresentation.m](RBAnnotationPresentation.m), [main.m](main.m).

- [ ] Separate package inspection, resource loading, text rendering and reader navigation from the large controller in small changes. Preserve behavior at each extraction. Represent all package rootfiles, ordered spine occurrences, non-linear content, navigation, media overlays and layout hints. Handle repeated resources by occurrence. Preserve unsupported items with a diagnostic.
- [ ] Replace the shared extraction folder that is cleared on a book change with publication-scoped caches. Index by package path, edition, parser version and resource generation. Hold a usage reference while a pane, thumbnail job or decoder needs a file. Retain the current two-slot audio limit. Invalidate outdated index receipts without touching the reading store.
- [ ] Define a versioned location containing edition digest, package path, spine occurrence, resource href, location type and fragment. Text includes source node/offset, quote and surrounding context. Fixed pages use page ID and normalized focal point. Audio uses resource and source time. An EPUB CFI may be exported only after it resolves against the original XHTML.
- [ ] Track source-to-rendered ranges through whitespace normalization, Unicode, attachments and small caps. Keep legacy offsets and fingerprints. Enrich existing records lazily after exact verification. Offer manual review for ambiguous or changed text. Do not silently relocate to a matching quotation elsewhere.
- [ ] Add fixtures for namespace variants, missing navigation, EPUB 2 NCX, repeated spine items, shared overlays, multiple rootfiles, embedded fonts, tables, SVG, mixed direction, CJK, ruby, vertical text and MathML. Implement the supported subset incrementally and document fallback for each remaining case. Distinguish standard font obfuscation from protected publications during inspection.

**Pass when** an existing annotated, narrated book survives relaunch, cache eviction, font changes and rotation. Duplicate text resolves to the same occurrence. Changed editions require review. Opening a second book cannot invalidate the first book's active resources. Test two stores interrupted between commits.

### R3 — Search, vocabulary, annotations and sharing

**Starting points** • [RBRenderedFind.m](RBRenderedFind.m), [RBFindLimits.h](RBFindLimits.h), [RBAnnotationUI.m](RBAnnotationUI.m), [RBReadingUI.m](RBReadingUI.m), [RBReadingStore.m](RBReadingStore.m).

- [ ] Retain chapter and book scopes, accent-insensitive matching, excerpts and verified jumps. Process large books in resumable batches with explicit coverage, cancellation and **More results**. Stream or chunk oversized chapters with overlap at match boundaries and deduplicate by source range. Keep memory limits. Clearly identify any unsearchable sections.
- [ ] Place **Define**, **Save word**, **Web search**, **Wikipedia**, **Highlight**, **Share** and **Listen from here** where applicable in a selection menu with overflow. Use the user's language for Wikipedia. Encode selected terms, show the provider and send only the chosen text after confirmation.
- [ ] Add vocabulary entries with term, language, reading context, source location, optional definition or personal note and review date. Provide search, review, edit, delete and export. Keep the system dictionary as an interactive lookup. Do not depend on extracting its definitions.
- [ ] Preserve current notes, highlights and bookmarks. Add stable record IDs, color or text labels, filters, import preview, duplicate detection and unresolved-location review. Continue reading the original JSON format. Export versioned JSON for round trips and plain text for people. Share selections with optional attribution and share chosen images through the system sheet.

**Pass when** a query finds an occurrence beyond the previous 256-section or 100-hit cutoff, cancellation remains responsive, Unicode selections survive reflow, unavailable dictionaries leave Save word usable, importing twice creates no duplicate, and canceling a share removes temporary files. Test export and import with a changed edition.

### R4 — Book details, asset collection and MP3 metadata

**Starting points** • [RBLibraryController.m](RBLibraryController.m), [RBLibraryCatalog.m](RBLibraryCatalog.m), [RBNativeImage.m](RBNativeImage.m), [RBAudiobooks.m](RBAudiobooks.m), [RBStandaloneAudioSession.m](RBStandaloneAudioSession.m).

- [ ] Preserve one-tap resume. Add a separate **Book details** action containing cover, creators, series, subjects, language, formats, compatibility warnings, reading and listening status, hierarchical TOC and an illustration strip. Previewing a book must leave the active reading session intact.
- [ ] Build a lazy book-wide asset index from the manifest and in-content references. Include captions, alternative text and source sections. Deduplicate repeated assets while retaining backlinks. Add single and multiple selection, zoom, collection membership, jump to source and explicit export of permitted local assets. Give large selections a size estimate, cancellation and cleanup.
- [ ] Index audio metadata asynchronously for the library and player. Prefer AVFoundation common metadata, then supported ID3 frames for title, artist, album, album artist, track/disc, genre and artwork. Preserve chapter markers and use filenames as a fallback. Bound image decoding and invalidate the cache after file replacement.

**Pass when** TOC links open the correct fragment, a repeated illustration has one thumbnail and multiple source links, a canceled export leaves the library intact, and ID3v2.3/v2.4, Unicode, missing, malformed and large-artwork fixtures browse without blocking playback.

### R5 — User fonts and live CSS

**Starting points** • [RBBookAppearance.m](RBBookAppearance.m), [RBReadingUI.m](RBReadingUI.m), [RBTextAudit.m](RBTextAudit.m), [RBPageMap.m](RBPageMap.m).

- [ ] Add **Aa → Fonts → Import** for local TTF/OTF files. Validate type and size, inspect family and variants, deduplicate by digest, register through supported Core Text APIs and persist the choice per book. Preview multilingual text. Handle missing glyphs, removed fonts and fallback on relaunch.
- [ ] Add **Aa → Custom CSS** with debounced preview, line-level diagnostics, Save, Cancel, Reset and last-known-good recovery. Save a versioned per-book overlay separately from the EPUB. Specify precedence for publisher styles, reader choices, user rules and accessibility overrides.
- [ ] Compile a documented subset into native text attributes. Begin with element/class selectors, font, color, alignment, margins, line height and paragraph spacing. Reject unsupported rules visibly, including network imports and transformations that hide or generate text. Expand coverage only with rendering fixtures.
- [ ] Stage reflow away from the visible page. Retain location and active audio, recompute page and highlight geometry, invalidate affected search caches and verify cue identities before committing. Revert invalid edits without losing the previous style.

**Pass when** preview and cancel are reversible, saved CSS and fonts survive restart, a missing font falls back cleanly, and the same passage, selection, bookmarks, notes, captions and SMIL cues resolve after style changes. Compare the original book digest before and after.

### R6 — Downloads, OPDS and live Storyteller acceptance

**Starting points** • [RBOPDSController.m](RBOPDSController.m), [RBOPDSCatalog.m](RBOPDSCatalog.m), [RBOPDSCore.c](RBOPDSCore.c), [RBStorytellerAcquisition.m](RBStorytellerAcquisition.m), [integration contract](STORYTELLER-INTEGRATION.md).

- [ ] Move transfer ownership from the catalog screen into an app-level manager. Expose a queue with progress, pause, resume, retry and cancel. Introduce direct URL import for supported documents and audio. Reuse download limits, free-space checks, content validation, collision-safe naming and atomic publication. Show unsupported types explicitly.
- [ ] Restore transfer records before orphan cleanup. Persist a private partial-file reference, verified byte count, total size, account/source identity and a strong server validator. Exclude session secrets and transient signed URLs. Resume only on a matching byte range and unchanged representation. Safely restart on a full response, invalid range or changed source. Recompute the final digest before publishing.
- [ ] Exercise iOS background transfer using the actual signing and system lifecycle. Reconcile system tasks on relaunch. If background execution is unavailable, keep a clearly labeled paused job that can resume in the foreground.
- [ ] Extend the existing OPDS 1.2 and 2.0 subset with saved catalogs, search templates, navigation history, localized labels, facets and paging. Validate supported acquisition chains and show why unsupported purchases, loans or protected formats cannot open. Test slow catalogs, pagination loops, partial feeds and malformed entries.
- [ ] Run the complete production UI path with an authorized Storyteller 2.14.23 test account and a multi-chapter fixture. Sign in, acquire, reopen, preview server position, apply each anchor independently, publish, check from a second client, resolve conflict, change edition and sign out. Verify Keychain readback across restart on the target build. Use explicit session-only mode if unavailable.

**Pass when** a mid-transfer kill, disk exhaustion, replacement on the server, duplicate destination and cancellation during validation all leave exactly one valid final file or a recoverable state. Confirm live operation separately from simulated API tests. Never carry a session to a different source.

### R7 — Remote audio playback

**Starting points** • [RBStandaloneAudioSession.h](RBStandaloneAudioSession.h), [RBAudioSessionCoordinator.m](RBAudioSessionCoordinator.m), [RBMediaControls.m](RBMediaControls.m), [RBListeningPolicy.h](RBListeningPolicy.h).

- [ ] Introduce a source descriptor and player interface. Retain the local AVAudioPlayer path. Implement a remote AVPlayer adapter for supported direct MP3 and M4B resources. Keep one playback owner across remote, local, ABZ and EPUB sources.
- [ ] Offer **Stream** and **Download** when the source supports both. Expose buffering, retry, seek availability, speed, sleep, background controls and offline status. Persist source time and edition identity. Resume only after explicit Play. Bound buffering and discard stale callbacks after source changes.
- [ ] Verify server resource identity and duration before using remote audiobook locators. A Storyteller packaged audiobook ZIP requires resolvable media resources or a download-first path. Never advertise a package as directly playable. Extend streaming to synchronized EPUB audio only after cue and source-time equivalence is demonstrated.

**Pass when** sound begins before a large file finishes downloading, seeking works against a range-capable server, unsupported seeking is visible, and connection loss, lock, interruption, sleep and handoff do not produce duplicate playback or move the manual reading anchor.

### R8 — Personal server backup and synchronization

**Starting points** • [RBStorytellerReader.m](RBStorytellerReader.m), [RBStorytellerSync.m](RBStorytellerSync.m), [RBStorytellerPosition.m](RBStorytellerPosition.m), R2 companion database.

- [ ] Keep Storyteller's one shared sentence per account and book. Allow an explicit choice of which local position to publish or apply. Preserve the other anchor. After a conflict fetch the remote version, show both and ask for a decision. Opt-in automation must select its source anchor and pause on conflict.
- [ ] Add a separate provider interface for backup and richer sync. Proposed first provider is a personal WebDAV server with HTTPS and conditional writes. Verify capabilities before enabling multi-device writes. Offer manual snapshot export/restore if the provider cannot detect conflicts. Do not rely on an undocumented Storyteller annotation API.
- [ ] Use versioned records with stable IDs, edition mapping, base revisions, pending edits and deletion markers. Synchronize reading/listening, bookmarks, notes, highlights, vocabulary, collections and optional preferences separately. Provide opt-in book file backup with checksums and a restore preview. Keep caches, imported font binaries and session data out of ordinary sync.
- [ ] Make offline edits durable. Retry updates idempotently and scope queues by account. Preserve both conflicting edits until resolved. Require verified edition matches before applying locations. Make disconnect, local retention and remote deletion distinct actions.

**Pass when** two clients can edit offline and reconnect in either order without lost notes, duplicates, revived deletions or account crossover. Exercise interrupted upload, missing provider capability, restore to a fresh library, a changed EPUB and a 409 conflict on Storyteller.

### R9 — Fixed-layout pages and facing spreads

**Starting points** • [RBPackageProperties.h](RBPackageProperties.h), [RBTextAudit.m](RBTextAudit.m), [RBComics.m](RBComics.m), [RBComicArchive.m](RBComicArchive.m).

- [ ] Model package and per-item layout, intrinsic viewport, orientation, spread policy, page progression, left/right/center hints and mixed-layout transitions. Route each spine item to the appropriate renderer. Use the compatibility assessment from R1.
- [ ] Build single-page display first with bounded raster decoding, static SVG and a measured positioned-XHTML profile. Reuse existing pan and zoom behavior. Provide selectable text, links, note targets, alternatives and timed overlay rectangles when source semantics permit. Record unsupported content precisely. Image-only pages cannot provide selection without a text layer.
- [ ] Compose facing pages after single-page fidelity passes. Honor forced sides, blanks, solo covers, spread restrictions and RTL ordering. Fit pages to their own viewports. Save a logical page identifier plus normalized focal point so changing spread mode preserves place. Evict off-screen surfaces under pressure.

**Pass when** reference images and hit targets agree in portrait and landscape for single pages, covers, forced blanks, RTL spreads, asymmetric pages and mixed layouts. Reopen at the selected page, rotate during narration and traverse a high-resolution title on the mini without losing a page or exceeding the measured memory budget.

### R10 — Panels, multiple renditions and parallel text

**Starting points** • [main.m](main.m), [RBReadingUI.m](RBReadingUI.m), R2 locations and caches, R4 asset model.

- [ ] Add a pane coordinator with a primary reading view and resizable secondary panel for Contents, notes, dictionary, media or another text. Each reading pane has independent layout, cancellation and saved location. Collapse to a switcher at narrow widths or under memory pressure. Keep a single narration owner and an explicit destination for server actions.
- [ ] Enumerate EPUB 3 rootfiles, display rendition metadata and allow manual selection. Parse declared mappings between selectable renditions. Support user-paired editions and manual passage pairing when author links are missing. Multiple rootfiles alone do not prove that two texts correspond.
- [ ] Offer independent scrolling, jump to counterpart and optional linked navigation. Resolve mapped fragments with a single initiating event to avoid feedback loops. Clearly indicate missing mappings. Scope search, annotations and progress to the active rendition. Never infer translation alignment from equal page numbers or percentages.

**Pass when** different-length bilingual chapters stay aligned at declared points, missing links leave the other pane intact, duplicate IDs across packages do not collide, and resizing, memory pressure, reopen and switching narration preserve both locations.

### R11 — Localization, user guidance, usability and accessibility

Begin these changes in R1. Include new strings, accessibility behavior, documentation and tests in every feature change.

- [ ] Extract visible text, errors, date/number formatting, plural rules, accessibility names and hints from native controllers into keyed resources. Update [build.py](build.py) to package resources deterministically. Provide a translator template and bounded PO import with preview, language selection, fallback and removal. Validate placeholders and supported plural forms before activation. Test incomplete, malformed, long and RTL translations.
- [ ] Preserve the current distinction between **Contents**, **Reading tools**, **Aa**, **Sources** and the playback dock. Reduce menu crowding by grouping actions by task. Keep Play, Follow and Sleep discoverable. Test reader widths 320, 375, 699, 700, 768 and 1024 points and the actual mini in both orientations.
- [ ] Ship an offline, searchable manual, a skippable first-run walkthrough and contextual help. Cover importing, finding a passage, saving a word, exporting a note, independent playback, resetting styles, offline recovery, server conflicts and accessibility. Version the manual with the app and check menu labels against production UI.
- [ ] Maintain automated checks for labels, 44-point targets, focus order, adjustment actions, text scaling, contrast and non-color cues. Physically test VoiceOver speech, gestures, table navigation, selection, reading order, modal focus return, accessible seeking and full-screen exit. Include Switch Control where supported. Test TalkBack in A1.
- [ ] Observe readers completing representative tasks without coaching. Record completion, wrong turns, failures and time. Proposed target is at least four of five participants completing each core task unassisted, with no blocker in any assistive-technology path. Rework and repeat failed tasks.

**Pass when** a new reader can import, find, annotate, return to the same passage and resume audio independently using the shipped help. A translated interface must recover to the bundled language offline. Preserve separate records for automated checks and observed physical use.

## A1 — Android and web implementation

**Scope.** This addresses the Android pagination, iframe and JavaScript requests while preserving existing EPUB, CBZ and ABZ workflows. Native iOS continues to render reflowable content with Core Text.

- [ ] **Compatibility and migration.** Reproduce the historical Cordova build in isolation. Inventory storage, file access, intent, audio and lifecycle plugins. Select the minimum supported Android and WebView versions from the results. Before changing the app origin, export [legacy localStorage](../../../cordova/src_minstrel/www/js/rb.storage.js) through an upgrade-compatible build. Preserve library IDs, file associations, preferences, bookmarks where present and media positions. Test duplicate and interrupted imports. If signing continuity is unavailable, ship an explicit export/import path.
- [ ] **Application structure.** Introduce typed modules, a small component framework such as Preact after compatibility testing, and adapters for platform APIs. Port one screen at a time. Separate storage, publication parsing, rendering, audio timing and lifecycle logic. Retire jQuery Mobile only after old-reader behavior and the data migration pass.
- [ ] **Publication isolation.** Replace direct HTML injection and global stylesheet rewriting in [rb.epub.reader.js](../../../cordova/src_minstrel/www/js/rb.epub.reader.js). Use a sandboxed iframe with a dedicated offline publication resource resolver. Keep app storage and Cordova APIs outside it. Run only the trusted reader adapter, disable publisher scripts by default and constrain communication to typed, validated navigation, selection, layout and media-overlay events. Recreate the frame when changing publications.
- [ ] **Pagination.** Replace redraw delays with measured layout after fonts, images and viewport dimensions settle. Save a logical text anchor before reflow, recompute column geometry and restore that anchor. Handle RTL progression, oversized media and long tables. Use scrolling when layout cannot stabilize. Retain legacy single-page fixed layout and translation panels while migrating.
- [ ] **Acceptance.** Test physical phone and tablet on the oldest supported and current WebViews. Check unchanged shell styling, independent duplicate IDs, offline resources, media overlays and assistive navigation. Forward then backward traversal must reproduce passages without gaps or duplicates. Confirm process restart, rotation, font changes and interrupted upgrades preserve reading state.

## Release and recovery checklist

Use the [verification procedure](VERIFICATION.md) and [source packaging guide](SOURCE-PACKAGE.md). Keep candidate-specific evidence with the commit, build, archive digest, fixture versions, device, OS, run ID and measured results. An unexecuted check remains open.

| Stage | Required checks |
|---|---|
| Every change | Run the portable C and offline Python suites with warnings as errors. Add matching regressions for every bug and test failure paths. Run Android unit and browser tests for changed web modules. |
| Integration | Build ordinary and isolated validation bundles. Run changed-area native fixtures and existing reader, storage, appearance, OPDS, comics, audiobook and SMIL checks as relevant. Exercise both EPUB audio backends. Verify all new files are included by the build and source package. |
| Candidate | Reproduce objects and signed/unsigned archives independently. Use device screenshots for rendering. Compare launch, chapter turn, reflow, search, memory, cache size and playback continuity against the same 0.36 inputs. Investigate regressions before release. |
| Real hardware and services | Check rotation, touch, VoiceOver, lock, background audio, interruption, reboot, sustained playback and low storage. Separately record simulated and live Storyteller, personal server and streaming results. Retain redacted evidence only. |
| Upgrade and rollback | Back up books, database and related files consistently, preferences, companion data and prior build. Prove restoration on a copy first. Check row content, integrity, two paused launches, independent positions, bookmarks, notes and appearance. Exercise downgrade and re-upgrade while retaining new data. |

Run host checks from the repository root with a matching host SQLite development package. The current dev environment also supports the documented `SQLITE_FLAGS` override with the staged 3.45.1 header and installed runtime.

```sh
# On dev, use the staged headers if the standard SQLite headers are unavailable.
if ! pkg-config --exists sqlite3; then
    includes="$PWD/../../minstrel-builds/libron-v35-20261210/host-sqlite/usr/include"
    if test -f "$includes/sqlite3.h"; then
        export SQLITE_FLAGS="-I$includes -l:libsqlite3.so.0"
    fi
fi
CFLAGS='-O2 -Wall -Wextra -Werror' python3 -B tools/ios8/full-native/tests/run-host.py
```

**Release policy.** Keep new persistence, renderer, synchronization and media behavior independently switchable until accepted. If a candidate corrupts a location, moves the other anchor, loses a user record, publishes a partial book or fails restoration, stop rollout. Disable the affected path, retain diagnostics and recover from a verified copy. Reconcile any newer user edits before replacing a live store.

## Coverage of the original checklist

Each row names the primary owner and the user-visible proof of completion. The broader tests above still apply.

| # | Request | Work | Proof |
|---:|---|---|---|
| 1 | Full-text and external search | R3 | Find a late match, then send a selected term to the chosen provider. |
| 2 | Dictionary and vocabulary | R3 | Define, save, review, edit and export a word with context. |
| 3 | Notes, highlights, bookmarks | R2, R3 | Reopen after reflow and round-trip records without duplication. |
| 4 | Asset drawers and extraction | R4 | Browse the whole book, collect and export selected illustrations. |
| 5 | Sharing | R3, R4 | Share a passage, notes or image and verify cancellation cleanup. |
| 6 | Cloud and personal server | R6, R8 | Demonstrate a real Storyteller round trip and two-client personal sync. |
| 7 | In-app downloads | R6 | Acquire through a catalog and a direct URL, interrupt and resume. |
| 8 | User fonts | R5 | Import a font, reopen the book, remove the font and recover. |
| 9 | Live CSS | R5 | Preview, cancel, save, relaunch and reset a per-book rule. |
| 10 | OPDS | R6 | Browse, search, page and acquire from Atom and JSON catalogs. |
| 11 | EPUB parsing | R1, R2, R9 | Import and open agree across the declared compatibility corpus. |
| 12 | Isolated iframe | A1 | Book CSS and IDs cannot alter the app shell or another publication. |
| 13 | Pagination, especially Android | R2, R5, A1 | Preserve the same passage through reflow without skips. |
| 14 | Progress | R1 | Verify single-section, unequal-section and separate listening cases. |
| 15 | Facing fixed-layout pages | R9 | Verify spread hints, cover, blanks, rotation and RTL. |
| 16 | Parallel text | R10 | Switch and link mapped renditions of unequal length. |
| 17 | Split screens and panels | R10 | Resize, collapse and restore both pane locations. |
| 18 | Metadata, TOC and asset preview | R4 | Preview and jump to a chapter or illustration without losing resume. |
| 19 | ID3 | R4 | Show embedded tags and artwork in the library before playback. |
| 20 | Remote audio | R7 | Play before the full download and recover after network loss. |
| 21 | Archive handling | R1 | Reject inadequate space and recover a late failed extraction. |
| 22 | JavaScript refactoring | A1 | Replace legacy screens incrementally and prove upgrade compatibility. |
| 23 | User localization | R11 | Import, validate, activate and remove a PO translation. |
| 24 | Manual and tutorial | R11 | Complete first-run tasks from offline help. |
| 25 | UI and UX | R11 | Compare physical task completion and correct observed failures. |
| 26 | Accessibility | R11, A1 | Complete core tasks with VoiceOver and TalkBack on devices. |
| 27 | Formal testing | R1–R11, A1 | Record automated, physical, recovery and release results per candidate. |
