# Minstrel Text 0.39.1 implementation checklist · build 41

**Target** • iPad mini 1, ARMv7, iOS 6.1.3. The [classic build](build.py) uses a 6.1 deployment target, UIKit, Core Text and DTCoreText. The separate iOS 8 build remains a compatibility target. Reading local books works offline without an account.

This checklist tracks the [27 original requests](../../../README.md#limitationsmissing-featurestodo-list) against the native source on dev. The [0.37 milestone](MILESTONE-0.37.md) introduced the classic reader and R1. [0.37.1](MILESTONE-0.37.1.md) added developer launch and a foreground File Sharing mailbox for the separate Minstrel Checks app. See [remote validation](REMOTE-VALIDATION.md) for both mechanisms. The incremental 0.40 implementation and current acceptance state are tracked separately in [MILESTONE-0.40.md](MILESTONE-0.40.md); this 0.39.1 checklist remains the original roadmap baseline.

**How to read the checklist** • `[x]` means implemented within the stated limits. `[-]` identifies a partial implementation with remaining work. `[ ]` marks pending work. Canceled items are outside the iOS scope. No implementation marker implies a device, live-service or release result. Each **Pass when** paragraph remains an acceptance criterion for the candidate.

## Reading directly from Storyteller

[Build 40](MILESTONE-0.39.md) introduced online EPUB reading and concurrent transfers. [Build 41](MILESTONE-0.39.1.md) adds inline catalog search, online text search, adaptive one-to-three connection transfers, recovery of completed downloads and handoff from an open book to its verified offline copy. The signed catalog and personal library share local study and reading records on newly verified read-alongs. Temporary caches and offline acquisition remain separate. Live device and physical accessibility results are tracked separately for each build.

## Native scope

| Work | Status | What the source supports | Remaining scope or limit |
|---|---|---|---|
| R1 | `[x]` | [Package checks](RBPackageInspection.m), measured progress and leased archive generations | Progress stays section-only until required lengths are available. |
| R2 | `[-]` | [Publication model](RBPublicationModel.m), [source anchors](ID3-AND-ANCHORS.md) and a restore journal | Verify complex layouts visually and extend portable locations to fixed pages. |
| R3 | `[x]` | [Resumable search](FULL-TEXT-SEARCH.md), [vocabulary, notes, lookup and sharing](STUDY.md) | Search reports unavailable sections, including XHTML over 512 KiB. |
| R4 | `[x]` | [Book details and illustrations](RBBookDetails.m), [ID3 metadata](ID3-AND-ANCHORS.md) | Share image previews or save verified JPEG, PNG and GIF originals in Documents. |
| R5 | `[x]` | [Font import and per-book CSS](CUSTOM-CSS.md) with reversible sample preview | The regular reader supports a documented CSS subset. |
| R6 | `[-]` | [Direct downloads, resume and OPDS](TRANSFERS-AND-STREAMS.md) | The iPad verified adaptive rates, interrupted transfer recovery and live reading. Process restarts and account-write workflows have separate limits. |
| R7 | `[-]` | [AVPlayer streaming](RBRemoteAudioSource.m) for public MP3 and M4B files | Online read-alongs fetch nearby narration tracks into a temporary cache. Direct stream recovery still needs wider testing. |
| R8 | `[-]` | [Local and WebDAV snapshots](BACKUP-AND-RESTORE.md), [EPUB backups](RBBookBackupController.m), [study merge](RBStudyMerge.m) | Review and retry are manual. Test two-client convergence and conflict recovery. |
| R9 | `[-]` | [Basic fixed pages](RBPublicationPage.m) and [facing spreads](RBSpread.h) | Complex positioning and timed narration in the workspace remain open. |
| R10 | `[-]` | [Two panes, mappings and manual pairing](RBPublicationWorkspace.m) | Section search and workspace notes are separate from regular reader tools. |
| R11 | `[-]` | [PO language packs](RBLocalization.m), [offline guide](USER-GUIDE.md), [walkthrough](RBWelcome.m) and [test runner](tests/run-host.py) | Finish string coverage, physical accessibility checks and observed usability studies. |
| A1 | Canceled | Cordova, JavaScript refactoring, iframe rendering and Android pagination | The current release targets native iPad reading. |

### Device and service acceptance to record

Use a candidate-specific build ID, fixture, device, OS and run ID. Keep automated results separate from observed behavior. Record CPU, peak memory, cold and warm timings and visible output where relevant.

- [ ] **Layout.** Compare an image-backed page, SVG page, absolutely positioned XHTML page and a two-page spread against reference screenshots. Include one SMIL-timed text region. Check hit targets, orientation and memory pressure.
- [ ] **Two panes.** Open unequal bilingual chapters, flip, resize, rotate and induce memory pressure with narration playing. Check the single-pane fallback and both retained locations.
- [x] **Online reading.** Build 41 passed the trusted HTTPS check and read the authorized Moby Dick edition from Storyteller on Windows. Checks verified illustrations, adjacent text, silent audio preparation, cached navigation and recovery from an interrupted Wi-Fi transfer. See [the build record](MILESTONE-0.39.1.md).
- [ ] **Additional connectivity checks.** Exercise direct streaming, remote seeking, signed-in process death and sign-in persistence with the target signing setup.
- [x] **Remote validation.** [Build 39](MILESTONE-0.38.md) ran via USB launch and repeated foreground requests. The [sanitized results](tests/evidence/0.38-device-results.json) separate verified reports and reviewed captures from the missing local edition, account-dependent tests, hardware checks and iOS 8 modes.

## Engineering rules shared by all increments

1. **Keep the two positions independent.** Follow Off returns to the manual location without seeking or pausing. Follow On reveals listening without starting it. Only explicit playback intent starts audio. New searches, previews, styles, downloads and synchronization must preserve that contract.
2. **Preserve user data.** [RBReadingStore.m](RBReadingStore.m) rejects schema versions above 5. Keep existing tables, book keys, timestamps and per-book preferences readable by 0.36. Use a separately versioned companion database for new locations, study records and sync history. Keep one authority for each field. Reconcile cross-store operations from an idempotent journal on restart. Test interruption after each write. Never treat missing data after downgrade as an instruction to delete remote records.
3. **Keep heavy work off the UI thread.** Preserve main-thread ownership of the existing store and playback commands. Use serial workers for parsing, hashing, metadata, thumbnails and search. Check publication, pane and request generation before applying results. Cancel superseded work. Count bytes with overflow-safe arithmetic on ARMv7.
4. **Control resource use.** Retain existing archive and decoder budgets until candidate measurements support changes. Keep caches disposable and user files separate. Suspend prefetch before evicting visible work. Always preserve active audio, saved notes and original books.
5. **Protect the user's choices.** Web queries, asset exports, uploads and remote playback require explicit user action or a previously enabled preference. Keep original publications immutable. Include no account data, private books or device backups in fixtures, logs or release packages.

## Native implementation checklist

### R1 — Reliable imports, progress and recovery

**Source** • [Inspector](RBPackageInspection.m), [progress](RBReadingProgress.h), [catalog](RBLibraryCatalog.m), [archive service](../native/RBArchiveService.m), [cache generation](RBCacheGeneration.c).

- [x] Extract a shared package inspector with three results — supported within the declared profile, unsupported with a reason, or requires deeper inspection. Check container rootfiles, OPF version, manifest IDs, spine media types and references, package and item layout flags, and encryption declarations. Distinguish unsupported content from a corrupt file. A successful header check cannot guarantee every chapter will render.
- [x] Apply it to direct file import, catalog downloads and open. Show a reason before an unsupported download enters the readable library. Preserve user-owned local files. Keep the capability table and fixtures in step with the R9 workspace profile.
- [x] Measure progress using the lengths of linear sections and the clamped manual UTF-16 offset. The library caches comparable rendered lengths by edition and render profile. Supplementary sections retain the last main-text position. Unknown lengths show section information. **Mark as finished** is available at the true end. Listening progress uses elapsed audio time. R2 tracks the separate work on source coordinates.
- [x] Keep the existing 20,000-entry, 256 MiB/member, 2 GiB/batch and 64 MiB free-reserve checks. Account for staging plus retained files. Stage a complete cache generation, verify lengths and CRCs, then switch its completion record. Reclaim failed and orphaned generations safely on restart. Preserve the active cache and audio when a new batch fails.
- [x] Update [Find](FULL-TEXT-SEARCH.md), [Bookmarks](BOOKMARKS.md), [Annotations](ANNOTATIONS.md) and [OPDS](NATIVE-OPDS.md) instructions. Reader utilities open from **More** (VoiceOver label **Reading tools**). Catalogs open from **Library → Sources → Online catalogs**.

**Pass when** a one-section book starts below 100%, unequal-length chapters give proportionate progress, narration alone leaves reading unchanged, and an interrupted upgrade restores all prior state. Include unsupported downloads and a full-disk failure after the first successful archive member.

### R2 — Publication model, portable locations and cache ownership

**Source** • [Publication model](RBPublicationModel.m), [page loader](RBPublicationPage.m), [native renderer](RBTextAudit.m), [portable positions](RBPortableLocation.m), [source mapping](RBSourceAnchor.m).

- [-] Package inspection, workspace page loading and pane navigation have separate modules. The model enumerates up to 16 rootfiles, ordered occurrences, non-linear items, navigation, media overlays and layout hints. Unsupported spine media receive diagnostics. Repeated items and shared overlays use the workspace. The regular reader still combines rendering and index preparation in RBTextAudit and coordinates navigation in main.m.
- [x] Keep active generation leases for the regular reader and its two audio slots. The workspace and illustration browser read bounded members from their own publication models, with identity checks and per-model caches. Structure and index receipts can be invalidated independently of the reading store.
- [-] Version 1 snapshots bind a full EPUB digest to the package, occurrence, resource, fragment, text fingerprint and context, with verified source node/offset when available. Audio stores the resource and source time. Page identity, zoom and normalized focal points are saved locally in the workspace. Portable fixed-page snapshots and verified CFI export remain open.
- [-] Verify whitespace, canonical Unicode, attachments and small caps against the source before enriching a reading anchor. Keep the rendered offset if a match is ambiguous. Study import separately flags unmatched records for review. Extending source coordinates to every legacy note, bookmark and progress calculation remains open.
- [-] [Reliability fixtures](tests/make-reliability-fixtures.py) and [workspace tests](tests/test-publication-workspace.c) cover examples including NCX, alternate rootfiles and layout rules. The reader distinguishes common font obfuscation from other protection declarations. The [EPUB profile matrix](EPUB-PROFILE.md) records inspection, source coverage and fallbacks for namespaces, missing navigation, repeated resources, shared overlays, embedded fonts, tables, SVG, mixed direction, CJK, ruby, vertical text and MathML. Complex layout still needs a visual reference corpus.

**Pass when** an existing annotated, narrated book survives relaunch, cache eviction, font changes and rotation. Duplicate text resolves to the same occurrence. Changed editions require review. Opening a second book cannot invalidate the first book's active resources. Test two stores interrupted between commits.

### R3 — Search, vocabulary, annotations and sharing

**Source** • [Find](RBRenderedFind.m), [study tools](RBStudy.m), [study storage](RBStudyStore.m), [verification and import](RBStudyImport.m), [reading store](RBReadingStore.m).

- [x] Preserve chapter and whole-book scopes, case- and accent-insensitive matching, excerpts and verified jumps. **Stop** and **More results** page through batches of 256 sections or 100 results. Overlapping 16,384-unit search windows avoid duplicate results. Report skipped, missing, oversized or unrenderable sections. The 512 KiB per-section XHTML limit remains.
- [x] Place **Define**, **Save word**, **Web search**, **Wikipedia**, **Highlight**, **Share** and **Listen from here** where applicable in a selection menu with overflow. Use the user's language for Wikipedia. Encode selected terms, show the provider and send only the chosen text after confirmation.
- [x] Add vocabulary entries with term, language, reading context, source location, optional definition or personal note and review date. Provide search, review, edit, delete and export. Keep the system dictionary as an interactive lookup. Do not depend on extracting its definitions.
- [x] Preserve existing notes, highlights and bookmarks. Add stable IDs, text labels, filters, import preview, duplicate detection and unresolved-location review. Accept version 1 notes exports and version 2 study JSON. Export versioned JSON or plain text and share selections with optional book attribution. R4 covers sharing selected illustrations.

**Pass when** a query finds an occurrence beyond the previous 256-section or 100-hit cutoff, cancellation remains responsive, Unicode selections survive reflow, unavailable dictionaries leave Save word usable, importing twice creates no duplicate, and canceling a share removes temporary files. Test export and import with a changed edition.

### R4 — Book details, asset collection and MP3 metadata

**Source** • [Details](RBBookDetails.m), [illustrations](RBNativeImage.m), [audio library](RBAudiobooks.m), [metadata](RBID3Metadata.m), [decoder](RBID3.c).

- [x] Keep one-tap resume and a separate **Book details** action. Show the cover, creators, series, subjects, languages, EPUB version, compatibility warnings, reading and listening status, hierarchical contents and illustration previews when present. The preview loads the first valid primary package on its own queue.
- [x] Index manifest illustrations and in-content references, keep captions, alternative text and source links, and deduplicate by resource path. Support zoom, jump to source, a Saved collection, selection of up to eight images, size estimates and cancellation. The share sheet receives previews up to 768 pixels. Use **Save originals to Documents** for a confirmed batch of JPEG, GIF or PNG files. SVG is preview-only.
- [x] Index audio metadata asynchronously for the library and player. Prefer AVFoundation common metadata, then supported ID3 frames for title, artist, album, album artist, track/disc, genre and artwork. Preserve chapter markers and use filenames as a fallback. Bound image decoding and invalidate the cache after file replacement.

**Pass when** TOC links open the correct fragment, a repeated illustration has one thumbnail and multiple source links, a canceled export leaves the library intact, and ID3v2.3/v2.4, Unicode, missing, malformed and large-artwork fixtures browse without blocking playback.

### R5 — User fonts and live CSS

**Source** • [Fonts](RBUserFonts.m), [CSS compiler](RBCustomCSS.c), [overlay](RBCSSOverlay.m), [settings](RBTypographyUI.m), [per-book storage](RBBookAppearance.m), [native checks](RBAppearanceValidation.m).

- [x] Add **Aa → Fonts → Import** for local TTF/OTF files. Validate type and size, inspect family and variants, deduplicate by digest, register through supported Core Text APIs and persist the choice per book. Preview multilingual text. Handle missing glyphs, removed fonts and fallback on relaunch.
- [x] Add **Aa → Custom CSS** with debounced preview, line-level diagnostics, Save, Cancel, Reset and last-known-good recovery. Save a versioned per-book overlay separately from the EPUB. Specify precedence for publisher styles, reader choices, user rules and accessibility overrides.
- [x] Compile a documented subset into native text attributes. Begin with element/class selectors, font, color, alignment, margins, line height and paragraph spacing. Reject unsupported rules visibly, including network imports and transformations that hide or generate text. Expand coverage only with rendering fixtures.
- [x] Stage a new render on the publication worker before saving. Compare the rendered string, fragment ranges and logical cue text against the active chapter. Rebuild pagination and highlights at the reading anchor on success. A failed render retains the earlier options. Search sessions use captured render settings and verify the text when opening a hit.
- [ ] Verify contiguous forward and backward page traversal on iOS 6.1.3 after reflow and rotation. Check selection and highlight geometry against the same source passage.

**Pass when** preview and cancel are reversible, saved CSS and fonts survive restart, a missing font falls back cleanly, and the same passage, selection, bookmarks, notes, captions and SMIL cues resolve after style changes. Compare the original book digest before and after.

### R6 — Downloads, OPDS and live Storyteller acceptance

**Source** • [Queue](RBTransferManager.m), [persistent records](RBTransferRecord.m), [OPDS](RBOPDSCatalog.m), [Storyteller acquisition](RBStorytellerAcquisition.m), [integration contract](STORYTELLER-INTEGRATION.md).

- [x] Use the app-level [transfer manager](RBTransferManager.m) for catalog and direct EPUB, MP3 and M4B downloads. Expose progress, pause, resume, retry and cancel. Enforce file limits, free-space checks, content validation, collision-safe names and atomic publication.
- [x] Restore [transfer records](RBTransferRecord.m) before orphan cleanup. Persist public query-free transfers with private partial files and verified byte counts. Resume only with a matching strong ETag, known size, valid prefix digest and exact range. Restart safely after a full or inconsistent response. Verify the final SHA-256. Signed-in and query-bearing jobs remain session-only.
- [x] Read an eligible reflowable EPUB from the catalog without acquiring the full file. Prepare visible signed titles, fetch nearby text and audio, reuse small styled chapters, repair damaged cache entries and hand off to a verified local copy.
- [x] Sample one, two and three concurrent requests using real file data and reuse verified bytes after a broken connection. The paired iPad validated both ordinary and interrupted Wi-Fi transfers.
- [-] Checkpoint active transfers on background entry and resume eligible jobs when the same process returns. A manual pause or surviving public record after restart requires **Resume**. iOS 6.1.3 lacks background URL sessions. Test process termination and signed-in session loss separately.
- [-] Support saved public catalogs, bounded search templates, navigation history, localized labels, facets and paging for the OPDS 1.2 and 2.0 subset. Explain unsupported purchase, loan, indirect and protected links. Extended acquisition chains and testing against slow, cyclic, partial and malformed live feeds remain open.
- [ ] Run the complete production UI path with an authorized Storyteller 2.14.23 test account and a multi-chapter fixture. Sign in, acquire, reopen, preview server position, apply each anchor independently, publish, check from a second client, resolve conflict, change edition and sign out. Verify Keychain readback across restart on the target build. Use explicit session-only mode if persistent sign-in is unavailable.

**Pass when** a mid-transfer kill, disk exhaustion, replacement on the server, duplicate destination and cancellation during validation all leave exactly one valid final file or a recoverable state. Confirm live operation separately from simulated API tests. Never carry a session to a different source.

### R7 — Remote audio playback

**Source** • [Remote source](RBRemoteAudioSource.m), [standalone playback](RBStandaloneAudioSession.m), [streaming limits](TRANSFERS-AND-STREAMS.md).

- [x] Introduce a source descriptor and player interface. Retain the local AVAudioPlayer path. Implement a remote AVPlayer adapter for supported direct MP3 and M4B resources. Keep one playback owner across remote, local, ABZ and EPUB sources.
- [-] Offer **Stream** and **Download** for eligible public files. Surface buffering, retry and seek availability. Share standalone speed, sleep, interruption and Now Playing controls. Resume requires explicit Play. AVPlayer controls buffering. Confirm buffer pressure, network loss and background behavior on hardware.
- [-] Require a matching strong ETag, known length and duration before resuming a saved stream. Standalone AVPlayer streams require public URLs. For online synchronized EPUBs, range requests retrieve the relevant narration tracks into a bounded cache for AVAudioPlayer. The paired iPad prepared the first two Moby Dick chapter tracks silently and matched 106 and 64 cues. Audible live playback under changing network conditions still needs verification.

**Pass when** sound begins before a large file finishes downloading, seeking works against a range-capable server, unsupported seeking is visible, and connection loss, lock, interruption, sleep and handoff do not produce duplicate playback or move the manual reading anchor.

### R8 — Personal server backup and synchronization

**Source** • [Storyteller](RBStorytellerReader.m), [backup and recovery](RBPersonalBackup.m), [WebDAV transport](RBWebDAV.m), [study merge](RBStudyMerge.m), [book files](RBBookBackupController.m).

- [-] Keep Storyteller’s single shared sentence. Let the reader choose which local position to publish or apply. Preserve the other anchor and require a decision after a conflict. Automatic publishing from an opted-in anchor remains pending.
- [x] Support local export and restore plus a separate [HTTPS WebDAV client](RBWebDAV.m). Use conditional writes and explicit review. An existing resource without a strong ETag allows restore only. Storyteller remains independent of the backup format.
- [-] Snapshots include edition identity, versioned positions, study records with stable IDs and deletion markers, saved image references and optional appearance. Users can restore reading and listening separately. Collections currently merge by union. Independent synchronization of every field and collection removals remains open. Ordinary snapshots exclude caches, session data and font binaries.
- [x] Persist pending WebDAV uploads and base revisions by endpoint, account and edition. Check the reviewed revision before retry, retain a copy before replacement and ask about competing study edits. Keep disconnect, local retention and remote deletion distinct.
- [x] Offer an explicit **Library → Sources → Book backups** action. Save the original EPUB in an unencrypted `.mtbook` file with SHA-256. Preview the verified file before sharing or restoring a collision-safe copy. This backup is separate from study data and server snapshots.

**Pass when** two clients can edit offline and reconnect in either order without lost notes, duplicates, revived deletions or account crossover. Exercise interrupted upload, missing provider capability, restore to a fresh library, a changed EPUB and a 409 conflict on Storyteller.

### R9 — Fixed-layout pages and facing spreads

**Source** • [Page layout](RBPublicationPage.m), [spread rules](RBSpread.h), [page presentation](RBPublicationWorkspace.m).

- [x] Model package and per-item layout, intrinsic viewport, orientation, spread policy, page progression, left/right/center hints and mixed-layout transitions. Route each spine item to the appropriate renderer. Use the compatibility assessment from R1.
- [-] Render bounded raster images, static SVG and a basic positioned-XHTML profile. Offer pan, zoom, selectable text where present, page links, alternatives and timed passage targets. Report unsupported content and missing viewports. Complex positioning, detailed note hit targets and synchronized narration overlays remain open. Image-only pages lack selectable text.
- [x] Compose facing pages with side constraints, implicit blanks, solo covers, spread restrictions and RTL ordering. Fit each viewport and retain the focused occurrence, zoom and normalized focal point. Collapse spreads on memory pressure.

**Pass when** reference images and hit targets agree in portrait and landscape for single pages, covers, forced blanks, RTL spreads, asymmetric pages and mixed layouts. Reopen at the selected page, rotate during narration and traverse a high-resolution title on the mini without losing a page or exceeding the measured memory budget.

### R10 — Panels, multiple renditions and parallel text

**Source** • [Pane coordinator](RBPublicationWorkspace.m), [rendition model](RBPublicationModel.m), [workspace tests](tests/test-publication-workspace.c).

- [-] Open a resizable second reading pane with separate layout, pending requests and saved location. Below 680 points or under memory pressure the workspace can switch panes. Contents, notes and link lists open as tools. Dedicated dictionary and media side panels and pane-specific server actions remain open. The ordinary reader owns narration.
- [x] Enumerate EPUB 3 rootfiles, display rendition metadata and allow manual selection. Parse declared mappings between selectable renditions. Support user-paired editions and manual passage pairing when author links are missing. Multiple rootfiles alone do not prove that two texts correspond.
- [x] Allow independent scrolling, **Jump to counterpart** and optional linked navigation. Resolve only declared or user-paired positions. Report missing or ambiguous mappings and suppress reciprocal jumps. Scope saved places, workspace notes and section search to the rendition. Whole-book search and ordinary annotations remain in the regular reader.

**Pass when** different-length bilingual chapters stay aligned at declared points, missing links leave the other pane intact, duplicate IDs across packages do not collide, and resizing, memory pressure, reopen and switching narration preserve both locations.

### R11 — Localization, user guidance, usability and accessibility

**Source** • [Localization](RBLocalization.m), [PO validation](RBLocalizationPO.h), [welcome](RBWelcome.m), [manual](USER-GUIDE.md), [reader fixtures](RBReaderUIValidation.m).

The classic target uses fixed system interface sizes and adjustable book text. Physical observations and test reports belong in the candidate record.

- [-] Package a deterministic translation template and support translations of guide text and native control labels. Import bounded UTF-8 PO files with preview, language selection, English fallback, removal, placeholder checks and supported plural forms. Complete remaining native messages, accessibility strings, date and number localization. Test incomplete, malformed, long and RTL translations.
- [-] Keep **Contents**, **More**, **Aa**, **Sources** and the playback dock distinct. Keep Play, Follow and Sleep visible. The 0.38 changes address joined table fields, faint adjustment symbols and the night-mode title and timing labels. Review all three visually and exercise widths of 320, 375, 699, 700, 768 and 1024 points and both mini orientations.
- [x] Ship an offline, searchable manual, a skippable first-run walkthrough and contextual help. Cover importing, finding a passage, saving a word, exporting a note, independent playback, resetting styles, offline recovery, server conflicts and accessibility. Package the manual with the app and check menu labels in [guide tests](tests/test-user-guide.py).
- [-] Maintain automated checks for labels, 44-point targets, focus order, adjustment actions, text scaling, contrast and non-color cues. Physically test VoiceOver speech, gestures, table navigation, selection, reading order, modal focus return, accessible seeking and full-screen exit. Switch Control requires a later iOS version.
- [x] Add portable regressions for spread rules, transfer validation, ID3 parsing, CSS, study storage, localization and guide generation to [the host runner](tests/run-host.py). Extend the native [appearance](RBAppearanceValidation.m), [reader](RBReaderUIValidation.m), [OPDS](RBOPDSValidation.m) and [reliability](RBReliabilityValidation.m) suites.
- [ ] Observe readers completing representative tasks without coaching. Record completion, wrong turns, failures and time. Proposed target is at least four of five participants completing each core task unassisted, with no blocker in any assistive-technology path. Rework and repeat failed tasks.

**Pass when** a new reader can import, find, annotate, return to the same passage and resume audio independently using the shipped help. A translated interface must recover to the bundled language offline. Preserve separate records for automated checks and observed physical use.

## A1 — Canceled for this release

Cordova migration, JavaScript restructuring, sandboxed iframe rendering, Android pagination and TalkBack testing have been canceled. The native iOS reader uses Core Text and its own publication views. iOS pagination, text-anchor preservation, UI testing and accessibility remain in the active scope.

## Release and recovery checklist

Use the [verification procedure](VERIFICATION.md) and [source packaging guide](SOURCE-PACKAGE.md). Keep candidate-specific evidence with the commit, build, archive digest, fixture versions, device, OS, run ID and measured results. An unexecuted check remains open. The [0.36 baseline](MILESTONE-0.36.md) and [fixture guide](R1-FIXTURES.md) provide comparison inputs.

| Stage | Required checks |
|---|---|
| Every change | Run the portable C and offline Python suites with warnings as errors. Add matching regressions for every bug and test failure paths. |
| Integration | Build ordinary and isolated validation bundles for the classic target. Exercise reader, storage, appearance, OPDS, comics, audiobook, SMIL and changed-area fixtures. Check AVAudioPlayer on iOS 6.1.3. Keep scheduled-engine checks separate on iOS 8. Verify all new files are included by the build and source package. |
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

These rows preserve the original numbering. The proof column states what remains to be demonstrated for acceptance. Implementation status is independent of the candidate test record.

| # | Request | Work | Status | Acceptance proof |
|---:|---|---|---|---|
| 1 | Full-text and external search | R3 | `[x]` | Find a late match, then send a selected term to the chosen provider. |
| 2 | Dictionary and vocabulary | R3 | `[x]` | Define, save, review, edit and export a word with context. |
| 3 | Notes, highlights, bookmarks | R2, R3 | `[x]` | Reopen after reflow and round-trip records without duplication. |
| 4 | Asset drawers and extraction | R4 | `[x]` | Browse the whole book, collect and export selected illustrations. |
| 5 | Sharing | R3, R4 | `[x]` | Share a passage, notes or image and verify cancellation cleanup. |
| 6 | Cloud and personal server | R6, R8 | `[-]` | Demonstrate a real Storyteller round trip and two-client personal sync. |
| 7 | In-app downloads | R6 | `[x]` | Acquire through a catalog and a direct URL, interrupt and resume. |
| 8 | User fonts | R5 | `[x]` | Import a font, reopen the book, remove the font and recover. |
| 9 | Live CSS | R5 | `[x]` | Preview, cancel, save, relaunch and reset a per-book rule. |
| 10 | OPDS | R6 | `[-]` | Browse, search, page and acquire from Atom and JSON catalogs. |
| 11 | EPUB parsing | R1, R2, R9 | `[-]` | Import and open agree across the declared compatibility corpus. |
| 12 | Isolated iframe | A1 | Canceled | Outside the native iOS release. |
| 13 | Native pagination and reflow | R2, R5 | `[-]` | Preserve the same passage through reflow without skips. Android work is canceled. |
| 14 | Progress | R1 | `[x]` | Verify single-section, unequal-section and separate listening cases. |
| 15 | Facing fixed-layout pages | R9 | `[-]` | Verify spread hints, cover, blanks, rotation and RTL. |
| 16 | Parallel text | R10 | `[x]` | Switch and link mapped renditions of unequal length. |
| 17 | Split screens and panels | R10 | `[-]` | Resize, collapse and restore both pane locations. |
| 18 | Metadata, TOC and asset preview | R4 | `[x]` | Preview and jump to a chapter or illustration without losing resume. |
| 19 | ID3 | R4 | `[x]` | Show embedded tags and artwork in the library before playback. |
| 20 | Remote audio | R7 | `[-]` | Play before the full download and recover after network loss. |
| 21 | Archive handling | R1 | `[x]` | Reject inadequate space and recover a late failed extraction. |
| 22 | JavaScript refactoring | A1 | Canceled | Outside the native iOS release. |
| 23 | User localization | R11 | `[-]` | Import, validate, activate and remove a PO translation. |
| 24 | Manual and tutorial | R11 | `[x]` | Complete first-run tasks from offline help. |
| 25 | UI and UX | R11 | `[-]` | Compare physical task completion and correct observed failures. |
| 26 | Accessibility | R11 | `[-]` | Complete core tasks with VoiceOver on iOS 6.1.3. |
| 27 | Formal testing | R1–R11 | `[-]` | Record automated, physical, recovery and release results per candidate. |
