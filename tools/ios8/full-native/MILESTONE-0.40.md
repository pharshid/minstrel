# Minstrel Text 0.40 — implementation and acceptance checklist

**Target:** iPad2,6 / iOS 6.1.3 / ARMv7. Native Objective-C, UIKit, Core Text and DTCoreText.
**Starting point:** 0.39.1 build 41, source revision `96066229f3976a63b9d6a7285ad5d6828d9193b1`.
**Implementation state:** committed on local `ios8-modernization`; no matching remote branch is published.
**Rule:** implementation, host verification, isolated device verification, live service verification and physical observation are separate states. A source change is not a device pass.

## Preflight

- [x] Select the `dev` Remote runtime and inspect repository identity.
- [x] Confirm branch `ios8-modernization`, clean working tree and starting revision.
- [x] Search parent tree for `AGENTS.md`; none found.
- [x] Read implementation plan, 0.39.1 milestone, user guide, transfer guide, remote validation, verification and source-package instructions.
- [x] Inspect Windows deployment and 0.39.1 release artifacts.
- [x] Verify all 24 release checksums.
- [x] Run complete host test runner with `-O2 -Wall -Wextra -Werror`; all requested checks passed.
- [x] Check remote branch refs. Neither origin nor upstream publishes `ios8-modernization`; both expose only `master` at the older upstream merge. No newer commit for this branch was discoverable remotely.
- [x] Confirm Storyteller Windows service is running healthy and its paired-iPad gateway listener is active.
- [x] Confirm the paired USB iPad is visible to the native Windows pymobiledevice3 environment, iPad2,6 / iOS 6.1.3.
- [x] Recover the intermittent Windows-to-WSL command bridge; `UtilAcceptVsock` 110 recurred once and subsequent commands succeeded.
- [x] Launch isolated Checks through the existing iOS 6 debugserver service and verify advancing USB heartbeats.

## 0.40 workstreams

### A. Persistent authentication and session recovery

- [x] Audit the existing origin-scoped Keychain session implementation, expiry/rejection handling, explicit sign-out and session-only fallback.
- [x] Confirm no plaintext credential persistence or shared URL credential storage.
- [x] Identify the signing limitation: shipped reader and Checks binaries have no embedded entitlements; historical device evidence records `errSecMissingEntitlement (-34018)`.
- [x] Exercise the actual isolated-device Keychain path. The current run returned `errSecInteractionNotAllowed (-25308)` and retained the session-only fallback.
- [ ] Determine the actual iOS 6.1.3 Keychain access-group requirement with a supported signing identity and matching application identifier.
- [ ] Add profile/entitlement-aware signing only when the correct developer-supplied identity and access group are available; do not guess an access-group prefix or weaken device security.
- [ ] Verify add/read/update/delete and readback after a fresh process on the isolated Checks bundle.
- [ ] Verify expiry, server-side token rejection, account switch, origin switch, interrupted approval and recovery.
- [ ] Keep session-only login available and clearly explain when persistent sign-in is unavailable.

### B. Instant remote reading

- [ ] Trace catalog selection through title preparation, structure/index requests, first chapter retrieval, rendering and visible first page.
- [ ] Capture request counts, transferred bytes, queue delay, parse time, render time and main-thread work for cold and prepared opens.
- [ ] Prioritize the first visible readable text; defer artwork, non-visible metadata, narration and adjacent chapters.
- [ ] Coalesce duplicate catalog/open requests and cancel stale work on title, edition, account or screen changes.
- [ ] Preserve the existing cold/prepared performance baseline and final-page pixel regression checks.

### C. Intelligent bounded caching

- [ ] Audit current chapter, artwork and narration cache budgets, eviction and lifecycle behavior.
- [x] Use the last chapter-navigation direction to prioritize adjacent text and narration preparation; forward and backward order have explicit boundary behavior.
- [x] Add a memory-warning hook that invalidates queued speculative chapter/artwork/audio preparation while allowing an already active bounded fetch to finish.
- [ ] Bound memory, disk use, concurrent requests and outstanding callbacks under iOS 6 constraints.
- [ ] Verify cache invalidation for edition, account, origin, render-profile and style changes.
- [x] Add portable C ordering tests and an isolated-device fixture that cancels warmup during a fetch; `onlineMemoryPressureCancelsQueuedWarmup` passed.
- [ ] Complete broader memory/disk/concurrency budget and physical memory-warning/background/foreground stress checks.

### D. Opt-in synchronization

- [ ] Audit the existing explicit Storyteller sync path and companion-store/journal semantics.
- [ ] Define opt-in policy and per-record ownership for reading position, listening position, annotations, bookmarks and supported appearance metadata.
- [ ] Keep manual reading and listening anchors independent.
- [ ] Implement idempotent retry, stable IDs, deletion markers and explicit conflict resolution.
- [ ] Exercise writes only against generated isolated accounts and synthetic publications.
- [ ] Verify two-client convergence and interruption after each local/remote commit.
- [ ] Preserve all existing personal Storyteller positions; no live Moby Dick writes without fresh approval.

### E. Transfers and recovery

- [ ] Audit range scheduler, connection reuse, ETag/If-Range checks, retry and ordered writes.
- [ ] Preserve adaptive one-to-three concurrency and current best measured one-lane hotspot result.
- [ ] Add/extend tests for duplicate range coalescing, cancellation races, stale editions, connection reuse and disk-full recovery.
- [ ] Measure verified bytes written to the physical iPad, not merely server bytes sent.
- [ ] Keep completed-file verification separate from transfer progress.

### F. Reader ergonomics

- [ ] Review open/read/download/offline/retry transitions for unnecessary dialogs and duplicate work.
- [ ] Ensure progress, pause/resume and recovery actions are explicit and edition-aware.
- [ ] Keep offline download optional and avoid blocking first-page display on full-book transfer.
- [ ] Preserve local library identity, reading positions, notes, bookmarks, preferences and Storyteller associations.

## Verification and release

- [x] Complete baseline host runner passed.
- [x] Add cache-policy and warmup-cancellation regression tests; rerun the complete Linux host runner with warnings as errors.
- [x] Build ordinary reader and isolated Checks bundle for iOS 6.1 / ARMv7 (201 and 203 native source files respectively).
- [x] Verify pinned dependencies, deterministic two-path IPA/object builds and reader/Checks bundle separation. Both reproducibility runs and the delivery verifier passed.
- [x] Export the deterministic source-package archive from the final committed tree; record its commit and SHA-256 in the external source manifest.
- [x] Run native Windows MinGW C suites (14 passed, including the new cache policy) and 100 Windows Python tests. Eleven additional Python test cases could not initialize because the Windows MinGW environment lacks libxml2 development headers; the complete 111-test Linux runner passed.
- [x] Run isolated iPad Checks suites: reliability, reader, catalog-synthetic, appearance, SMIL and plain EPUB all passed.
- [x] Run offline synthetic Storyteller position and synchronization fixtures. No server position write was attempted.
- [ ] Obtain a fresh consistent backup of ordinary reader Documents, preferences, application support and transfer state.
- [ ] Rehearse restore on a copy and compare database integrity, exact rows, book digest, positions, notes, bookmarks and preferences.
- [x] Install the candidate only into isolated Checks and verify physical-device launch. First- and final-page screenshots were captured and visually reviewed; final-page ink checks were sufficient.
- [ ] Measure cold title open, prepared title open, adjacent navigation, memory and verified transfer throughput. The direct-hotspot identity issue currently blocks online device measurements.
- [x] Update user guide, transfer guide, verification, source-package instructions, remote validation and implementation-plan cross-reference.
- [x] Export the source package and SHA-256 manifest only from the final committed tree.
- [ ] Produce release manifest and SHA-256 sums; retain the prior release and verified rollback artifacts.
- [ ] Upgrade ordinary Minstrel Text in place only after all required pre-upgrade checks pass.
- [ ] Re-verify ordinary app identity, personal library and user data after upgrade.

## Current execution notes

- The complete Linux host runner passed after the 0.40 changes: 24 native C suites, 111 Python tests, OPDS tests and synthetic database restoration, with `-O2 -Wall -Wextra -Werror`.
- Windows Storyteller supervisor and local services are healthy. The HTTPS gateway listener is active, but the current Mobile Hotspot API client list contains only the repeater, not the paired iPad. The gateway's dynamic paired-address lookup therefore returns `None`; the fresh iPad health probe produced HTTP status 0 and no response bytes. Do not bypass the dynamic client check or pin an address manually. Connect the iPad directly to the Windows hotspot before retrying health, remote-reading and transfer tests.
- The paired iPad is visible over Windows USB and reports the expected model and iOS version.
- The final isolated Checks build (SHA-256 `1f60478e6f0034b7627291114c23edc31882420468c7761d8683c3a2034d1884`) was installed after backing up its Documents folder. The existing iOS 6 debugserver launched it successfully. Reliability, reader, catalog-synthetic, appearance, SMIL and plain EPUB suites passed; the final build's reader suite passed again. Thirty-one synthetic fixtures were transferred. No ordinary reader app was installed or upgraded.
- The Keychain code uses `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, origin-scoped records, readback, synchronized local mutation and safe session-only fallback. The current device read returned `-25308` (`errSecInteractionNotAllowed`); schema/scope and fallback assertions passed, but actual add/read/update/delete and persistence were not accepted. The shipped executable has no developer entitlements. Do not invent a signing identity or access group.
- Native Windows verification passed 14 MinGW C suites and 100 Python tests. Eleven additional Python test cases could not initialize because the Windows compiler environment lacks libxml2 development headers; those 11 passed in the full Linux host runner.
- The final ordinary iOS 6 IPA is 2,419,353 bytes (SHA-256 `ac4baa0c466469241ec3e0a86ddeb90f56e44eb85733ab376dc6871002dbe115`). The final isolated Checks IPA is 2,524,595 bytes (SHA-256 `1f60478e6f0034b7627291114c23edc31882420468c7761d8683c3a2034d1884`). Reader and Checks reproducibility runs compared 201 and 203 objects respectively and passed; the final iOS 6 delivery verifier passed.
- The final-page screenshot contains both expected text bands (31 and 26 ink rows) and was visually reviewed. The opening-page screenshot was also visually reviewed. Both captured reports remain private under the Checks run directory.
- No ordinary reader backup/restore rehearsal, ordinary reader installation, live Moby Dick approval, full-book transfer or server position write occurred. The previous live Moby Dick read-only approval is consumed; obtain fresh approval for any future interactive live check.
