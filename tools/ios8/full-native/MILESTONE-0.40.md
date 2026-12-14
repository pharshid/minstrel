# Minstrel Text 0.40 — implementation and acceptance checklist

**Target:** iPad2,6 / iOS 6.1.3 / ARMv7. Native Objective-C, UIKit, Core Text and DTCoreText.
**Starting point:** 0.39.1 build 41, source revision `96066229f3976a63b9d6a7285ad5d6828d9193b1`.
**Implementation state:** development candidates on local `ios8-modernization`; no matching remote branch is published. Candidate results below are not 0.40 release acceptance.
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
- [x] Confirm on the foreground, unlocked iPad that default, WhenUnlocked, WhenUnlockedThisDeviceOnly and AfterFirstUnlockThisDeviceOnly synthetic Keychain adds/queries return -25308, while complete-protection file read/write succeeds. Filtered Security service diagnostics matched missing-entitlement errors during the reader suite. The iOS 6 provisioning inventory contains zero profiles. See [KEYCHAIN-RECOVERY.md](KEYCHAIN-RECOVERY.md).
- [x] Implement read-only secure-storage retry and safe same-account/missing-record decision checks; isolated reader and full host checks pass. This does not resolve persistent Keychain access.
- [x] Verify app-only local signing on this already-jailbroken iOS 6.1.3 device. The matching application identifier and exact private Keychain group restored access without system changes.
- [x] Prepare the isolated Apple signing helper and verify its offline profile authorization and unsigned-package gates.
- [ ] Optional Apple-provisioned signing for other environments remains unverified. The current jailbroken device uses the verified app-only local signing option.
- [x] Verify add/read/update/delete and readback after a fresh process on the isolated Checks bundle. The synthetic session survived distinct process IDs and was removed with confirmed cleanup.
- [ ] Verify expiry, server-side token rejection, account switch, origin switch, interrupted approval and recovery.
- [x] Keep session-only login available and clearly explain when persistent sign-in is unavailable. Actual secure-storage acceptance remains a separate gate.

### B. Instant remote reading

- [x] Trace catalog selection through title preparation, structure/index requests, first chapter retrieval, rendering and visible first page.
- [x] Capture request counts, transferred bytes, parse time and cold/prepared first-section rendering on the physical iPad using a synthetic publication.
- [x] Text coalescing retains the existing limits of 2 MiB compressed XHTML, six contiguous text runs and 24 MiB expanded text. Preview indexing additionally requires at most 12 MiB combined expanded structure and text; eligible previews retain the first section. Books outside these limits use foreground preparation without a guaranteed prepared catalog index.
- [x] Adjacent chapters and narration remain deferred to direction-aware background preparation; artwork remains nonblocking.
- [x] Preserve final-page pixel regression checks; opening and final pages were visually reviewed on isolated Checks.
- [ ] Measure cold title open, prepared title open, memory and main-thread work for ordinary Moby Dick with a current authenticated session.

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
- [x] Preserve adaptive one-to-three concurrency; the physical synthetic trial sampled all three lanes and selected two within the tuner policy.
- [x] Exercise range scheduling, ordered writes and HTTP/1.1 connection reuse against the temporary synthetic endpoint (21 client requests, zero retries).
- [ ] Extend failure-injection tests for stale editions, disk-full recovery and interrupted range resume.
- [x] Measure verified bytes written to the physical iPad, not merely server bytes sent: 84,094,247 bytes were written, fsynced, re-read and SHA-256 verified.
- [x] Keep completed-file verification separate from transfer progress; the complete 84,094,247-byte file was fsynced and re-read for SHA-256 after transfer.

### F. Reader ergonomics

- [x] Diagnose the read-along square as U+2060 WORD JOINER and apply an iOS 6 presentation-only compatibility mapping. Native four-font geometry, logical source/offset preservation, other Unicode and appearance-change selection checks passed in the isolated retry candidate.
- [ ] Review open/read/download/offline/retry transitions for unnecessary dialogs and duplicate work.
- [ ] Ensure progress, pause/resume and recovery actions are explicit and edition-aware.
- [ ] Keep offline download optional and avoid blocking first-page display on full-book transfer.
- [ ] Preserve local library identity, reading positions, notes, bookmarks, preferences and Storyteller associations.

## Verification and release

- [x] Complete baseline host runner passed.
- [x] Add cache-policy and warmup-cancellation regression tests; rerun the complete Linux host runner with warnings as errors.
- [x] Build ordinary reader and isolated Checks bundle for iOS 6.1 / ARMv7 (201 and 203 native source files respectively).
- [x] Verify pinned dependencies, deterministic two-path IPA/object builds and reader/Checks bundle separation. Both fresh retry reproducibility runs and the delivery verifier passed.
- [x] Refresh the deterministic source-package archive after the caption and first-page fixes. Its external manifest records the exact exported commit, archive SHA-256 and tested candidate digests. The earlier `71f574954c13` archive remains historical.
- [x] Run native Windows MinGW C suites (14 passed, including the new cache policy) and 100 Windows Python cases (99 passed, one skipped). Eleven additional cases could not initialize because Windows MinGW lacks libxml2 development headers; those cases passed in the complete 111-test Linux run.
- [x] Run isolated iPad Checks suites: reliability, reader, catalog-synthetic, appearance, SMIL and plain EPUB all passed.
- [x] Run offline synthetic Storyteller position and synchronization fixtures. No server position write was attempted.
- [ ] Obtain a fresh consistent backup of ordinary reader Documents, preferences, application support and transfer state.
- [ ] Rehearse restore on a copy and compare database integrity, exact rows, book digest, positions, notes, bookmarks and preferences.
- [x] Install the candidate only into isolated Checks and verify physical-device launch. Earlier candidates supplied first- and final-page screenshots and sufficient final-page ink checks; no new screenshot is claimed for the caption retry.
- [x] Repeat synthetic physical-device acceptance on the caption retry candidate: native worker first-section render 3.305 seconds cold and 0.117 seconds prepared; transfer rate 35.17 Mbps, one selected lane, 21 requests and zero retries. Independent disk verification took 3.183 seconds afterward. Visible UIKit presentation latency remains unmeasured.
- [ ] Measure ordinary Moby Dick cold/prepared open, adjacent navigation and memory; a current authenticated session is required.
- [x] Update user guide, transfer guide, verification, source-package instructions, remote validation and implementation-plan cross-reference.
- [x] Export only from a clean committed tree; verify ZIP CRC, commit marker and every payload SHA-256. The allowlist includes 403 source/resource files and only the selected sanitized retry evidence, plus two archive metadata files.
- [ ] Produce release manifest and SHA-256 sums; retain the prior release and verified rollback artifacts.
- [ ] Upgrade ordinary Minstrel Text in place only after all required pre-upgrade checks pass.
- [ ] Re-verify ordinary app identity, personal library and user data after upgrade.

## Current execution notes

- The caption retry candidate is identified by the exact reader/Checks digests in [VERIFICATION.md](VERIFICATION.md) and [sanitized evidence](tests/evidence/0.40-caption-retry.json). Both still advertise 0.39.1/build 41. The full Linux host runner passed 24 C suites and 111 Python tests. Both signed and unsigned IPAs reproduced across two fresh staging paths, with 201 reader and 203 Checks objects identical; delivery verification passed.
- The exact Checks candidate passed reader and reliability on iPad2,6/iOS 6.1.3. All seven caption word-joiner checks, expanded background preview, compact foreground adoption and queued-warmup cancellation passed. Raw U+2060 added 32 points at 32-point type in Libron, Georgia and Palatino; the iOS 6 presentation mapping had zero advance in all four fonts. Helvetica already handled the original character without added width. These are native layout and source/selection checks, not new screenshot or manual gesture evidence.
- The fresh synthetic Wi-Fi retry downloaded, fsynced and independently re-read 84,094,247 bytes with the expected SHA-256. It used 21 transfer requests, zero retries and one selected lane after sampling all three options. The transfer rate was 35.17 Mbps; the subsequent disk reread took 3.183 seconds. Native worker first render took 3.305 seconds cold and 0.117 seconds from a prepared preview. Visible UIKit presentation latency and live Moby Dick performance were not measured. The temporary server exited successfully and its listener was confirmed absent. No fault was injected in this run.
- The paired iPad was directly recognized by Windows Mobile Hotspot after reconnection. Dynamic pairing and normal TLS verification remained enabled. The earlier exact health probe passed HTTP 200/57 bytes without trust changes.
- Earlier candidates passed catalog-synthetic, appearance, SMIL and plain EPUB and supplied the opening/final-page screenshots. Those results remain historical. The 31 synthetic fixtures were digest-verified and reused unchanged. Earlier Windows verification passed 14 MinGW C suites; 100 Python cases ran, with 99 passed and one skipped. Eleven additional cases lacked Windows libxml2 headers and passed in the full Linux runner.
- The retry's actual Keychain path still returned -25308 (errSecInteractionNotAllowed), with available=false and storageExercised=true. The origin/schema and session-only fallback checks passed; persistent add/read/update/delete and fresh-process recovery remain unaccepted. No signing identity or access group was fabricated.
- Ordinary-reader backup remains pending. Review of the historical Windows upgrade helpers confirmed coverage of Documents, Application Support, Preferences and MinstrelTransfers, but their backup is coupled to an old 0.39-to-0.39.1 installation and is not a suitable backup-only command. A fresh quiescent durable-data snapshot, exact restoration of every persistent database, decoded preferences and transfer-state conservation are required separately.
- No ordinary reader installation, ordinary durable-data backup/restore rehearsal, live Moby Dick network measurement, personal publication transfer or server position write occurred. A current authenticated session is needed for any interactive live-book check. Other unchecked 0.40 workstreams are not accepted by this caption retry.

- Local Keychain acceptance on 14 December 2026: isolated reader and cold seed/restore passed with local app-only entitlements. Default, WhenUnlocked, WhenUnlockedThisDeviceOnly and AfterFirstUnlockThisDeviceOnly probes all succeeded. No real account or system security change was involved. Host 24 C / 235 Python and matching delivery checks passed; see [0.40-local-keychain.json](tests/evidence/0.40-local-keychain.json). The ordinary candidate is separate from pending cache work.
