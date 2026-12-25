# Minstrel Text 0.40 · build 42

Minstrel Text 0.40 targets the first-generation iPad mini on iOS 6.1.3. It improves reading and listening to books stored on the iPad.

## What changed since 0.39.1

- **Play works from a cover.** On a page without audio, Play starts the next narrated section.
- **Narration continues.** Part titles and other sections without audio are passed over. After the last narrated section the reader shows the text that follows.
- **One bad timing entry no longer blocks a book.** The passage loses its audio and the rest opens normally. Missing or undeclared audio files are still refused.
- **The last open book returns after an update.**
- **New icons** from [Tabler Icons](icons/README.md). Sleep is a moon that shows the time left. Follow is a target with a solid center while on.
- **Read-along captions** no longer show a square where a book uses an invisible word joiner.
- **Online reading** prepares nearby sections in the direction of reading, keeps its caches within fixed budgets and can remember a sign-in on this iPad.

## Not in this release

Further server synchronization was removed from the 0.40 scope on 25 December 2026. The manual **More → Storyteller sync** action from earlier versions is unchanged. The pending-position journal is included in the source and tested in Minstrel Checks, but the reader does not use it.

No Storyteller server was running for the final candidate. Items below marked **Deferred** need a live server or a second client and have no 0.40 result: sign-in expiry and account switching, live timing for an online book, automatic or two-client synchronization, and failure tests for interrupted online transfers. Earlier online results on this page and in [0.39.1](MILESTONE-0.39.1.md) belong to the builds they name.

VoiceOver, complex fixed-layout pages and the two-pane workspace still need hands-on checks. See the [implementation checklist](IMPLEMENTATION-PLAN.md).

## Release acceptance

Recorded on 25 December 2026 on the paired iPad mini (iPad2,6, iOS 6.1.3).

| Package | SHA-256 |
|---|---|
| Reader | `f599792e52e92adcd24336f6e71365c58abcd17ccb6ba0b7612916513c8ef4d8` |
| Minstrel Checks | `1645daa81750029398813f906bc502d1b509257a7499db2c12c50248e94501be` |

- Host C and Python suites passed with warnings as errors. Both packages and every object matched across two separate builds, and both passed `verify-ios6-delivery.py`. Archive digests depend on the host zlib, so another system can produce different archives with the same contents.
- 19 automatic suites and 11 process-restart suites passed on the first 0.40 Checks build. The final Checks build changes only a test expectation; `reader`, `playback`, `text` and `gaps` passed again on it. The server-dependent, background, iOS 8 and hands-on suites were not run.
- Four complete read-along books were checked in Minstrel Checks. Every narrated passage matched the native text of its page, with no failed sections.

| Book | Sections | Narrated passages |
|---|---:|---:|
| Moby Dick | 145 | 10,181 |
| Dune | 141 | 18,571 |
| Count Zero | 73 | 7,293 |
| The Hobbit | 88 | 6,101 |

This compares text and starts muted playback. It does not judge whether the recorded voice is in time with the text.

The release reader was then installed in place over the personal library, from 0.39.1 build 41, after a fresh backup and host restore rehearsal. All 10 durable files matched after installation, and earlier reading places were unchanged after launch.

# Development record

**Target:** iPad2,6 / iOS 6.1.3 / ARMv7. Native Objective-C, UIKit, Core Text and DTCoreText.
**Starting point:** 0.39.1 build 41, source revision `96066229f3976a63b9d6a7285ad5d6828d9193b1`.
**Rule:** implementation, host verification, isolated device verification, live service verification and physical observation are separate states. A source change is not a device pass. Candidates recorded below advertised 0.39.1 build 41 until the final version change.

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
- [x] Exercise the actual isolated-device Keychain path. The initial unsigned package returned errSecInteractionNotAllowed (-25308); this diagnosis was superseded by the verified app-only local signing identity below.
- [x] Confirm on the foreground, unlocked iPad that default, WhenUnlocked, WhenUnlockedThisDeviceOnly and AfterFirstUnlockThisDeviceOnly synthetic Keychain adds/queries return -25308, while complete-protection file read/write succeeds. Filtered Security service diagnostics matched missing-entitlement errors during the reader suite. The iOS 6 provisioning inventory contains zero profiles. See [KEYCHAIN-RECOVERY.md](KEYCHAIN-RECOVERY.md). This was the pre-fix state; all four classes subsequently passed with local app-only entitlements.
- [x] Implement read-only secure-storage retry and safe same-account/missing-record decision checks; isolated reader and full host checks pass. The local signing correction subsequently restored persistent access.
- [x] Verify app-only local signing on this already-jailbroken iOS 6.1.3 device. The matching application identifier and exact private Keychain group restored access without system changes.
- [x] Prepare the isolated Apple signing helper and verify its offline profile authorization and unsigned-package gates.
- **Deferred.** Optional Apple-provisioned signing for other environments remains unverified. The current jailbroken device uses the verified app-only local signing option.
- [x] Verify add/read/update/delete and readback after a fresh process on the isolated Checks bundle. The synthetic session survived distinct process IDs and was removed with confirmed cleanup.
- **Deferred.** Verify expiry, server-side token rejection, account switch, origin switch, interrupted approval and recovery.
- [x] Keep session-only login available and clearly explain when persistent sign-in is unavailable. Persistent storage now passes synthetic add/read/update/delete and fresh-process recovery on this jailbroken device; real-account approval remains pending.

### B. Instant remote reading

- [x] Trace catalog selection through title preparation, structure/index requests, first chapter retrieval, rendering and visible first page.
- [x] Capture request counts, transferred bytes, parse time and cold/prepared first-section rendering on the physical iPad using a synthetic publication.
- [x] Text coalescing retains the existing limits of 2 MiB compressed XHTML, six contiguous text runs and 24 MiB expanded text. Preview indexing additionally requires at most 12 MiB combined expanded structure and text; eligible previews retain the first section. Books outside these limits use foreground preparation without a guaranteed prepared catalog index.
- [x] Adjacent chapters and narration remain deferred to direction-aware background preparation; artwork remains nonblocking.
- [x] Preserve final-page pixel regression checks; opening and final pages were visually reviewed on isolated Checks.
- **Deferred.** Measure cold title open, prepared title open, memory and main-thread work for ordinary Moby Dick with a current authenticated session.

### C. Intelligent bounded caching

- [x] Audit and implement current chapter, artwork and narration cache budgets and eviction. Chapter/artwork materialization targets 64 MiB / 64 evictable files per publication; immutable structure files and protected active resources are excluded. Audio archives target two 64 MiB slots, with a 128 MiB free-space reserve for speculative prefetch. Protected active resources can temporarily exceed these targets.
- [x] Use the last chapter-navigation direction to prioritize adjacent text and narration preparation; forward and backward order have explicit boundary behavior.
- [x] Add a memory-warning hook that invalidates queued speculative chapter/artwork/audio preparation while allowing an already active bounded fetch to finish.
- [x] Add eviction targets, bounded per-member extraction, per-batch range scheduling and queued-warmup cancellation under iOS 6 constraints. Physical synthetic LRU, active-audio protection, 1/2/3-lane sampling and warmup cancellation checks passed.
- **Deferred.** Audit edition/account/origin cache identity and structure/index reuse. The online reading key includes source identity, origin, account, book and edition validators; multi-style/render-profile invalidation and lifecycle stress remain pending.
- [x] Add portable C ordering tests and an isolated-device fixture that cancels warmup during a fetch; `onlineMemoryPressureCancelsQueuedWarmup` passed.
- **Deferred.** Complete full 64 MiB / 64-file saturation, aggregate cross-queue concurrency, actual OS memory-warning, and extended background/foreground stress checks. Eviction targets permit temporary exceptions for protected/active resources.

### D. Opt-in synchronization

- [x] Audit the existing explicit Storyteller sync path and companion-store/journal semantics. Existing position API is single-sentence and timestamp-ordered, not compare-and-swap; the pull-required preference marker does not persist a full pending proposal.
- [x] Define opt-in policy and ownership: one selected shared-sentence anchor for Storyteller, separate private WebDAV study/appearance snapshots; default disabled, no implicit pulls applied, no write on restoration or reflow. See STORYTELLER-INTEGRATION.md.
- **Deferred.** Existing explicit sync keeps manual reading and listening anchors independent; automatic integration and two-client verification remain pending.
- **Deferred.** Add portable pending-proposal recovery classification and 20 targeted cases. Durable SQLite journal storage with immutable operation IDs, dispatch marker and exact-record completion now passes host and isolated physical restart tests. Canonical digest adapter, production store integration, opt-in controls/scheduler and automatic WebDAV integration remain pending; existing manual WebDAV study merge has stable IDs and explicit tombstones.
- **Deferred.** Exercise writes only against generated isolated accounts and synthetic publications.
- **Deferred.** Verify two-client convergence and interruption after each local/remote commit.
- **Deferred.** Preserve all existing personal Storyteller positions; no live Moby Dick writes without fresh approval.

### E. Transfers and recovery

- **Deferred.** Audit range scheduler, connection reuse, ETag/If-Range checks, retry and ordered writes.
- [x] Preserve adaptive one-to-three concurrency; the physical synthetic trial sampled all three lanes and selected two within the tuner policy.
- [x] Exercise range scheduling, ordered writes and HTTP/1.1 connection reuse against the temporary synthetic endpoint (21 client requests, zero retries).
- **Deferred.** Extend failure-injection tests for stale editions, disk-full recovery and interrupted range resume.
- [x] Measure verified bytes written to the physical iPad, not merely server bytes sent: 84,094,247 bytes were written, fsynced, re-read and SHA-256 verified.
- [x] Keep completed-file verification separate from transfer progress; the complete 84,094,247-byte file was fsynced and re-read for SHA-256 after transfer.

### F. Reader ergonomics

- [x] Diagnose the read-along square as U+2060 WORD JOINER and apply an iOS 6 presentation-only compatibility mapping. Native four-font geometry, logical source/offset preservation, other Unicode and appearance-change selection checks passed in the isolated retry candidate.
- **Deferred.** Review open/read/download/offline/retry transitions for unnecessary dialogs and duplicate work.
- **Deferred.** Ensure progress, pause/resume and recovery actions are explicit and edition-aware.
- **Deferred.** Keep offline download optional and avoid blocking first-page display on full-book transfer.
- [x] Preserve local library identity, reading positions, notes, bookmarks and preferences. Verified by complete before-and-after comparison on every in-place update.

## Verification and release

- [x] Complete baseline host runner passed.
- [x] Add cache-policy and warmup-cancellation regression tests; rerun the complete Linux host runner with warnings as errors.
- [x] Build ordinary reader and isolated Checks bundle for iOS 6.1 / ARMv7 (201 and 203 native source files respectively).
- [x] Verify pinned dependencies, deterministic two-path IPA/object builds and reader/Checks bundle separation. Both fresh retry reproducibility runs and the delivery verifier passed.
- [x] Refresh the deterministic source-package archive after the caption and first-page fixes. Its external manifest records the exact exported commit, archive SHA-256 and tested candidate digests. The earlier `71f574954c13` archive remains historical.
- [x] Refresh the deterministic source-package archive for the verified local-Keychain/bounded-cache r3 candidate (source commit 6ff16c95af7ea4519d01c3820dcfcaa794ff28e9).
- [x] Run native Windows MinGW C suites (14 passed, including the bounded-cache policy) and 222 Windows Python cases (218 passed, four skipped). Eleven libxml2-dependent cases could not initialize because Windows MinGW lacks development headers; those cases passed in the complete Linux host runner. Two offline OPDS cases were not included in the Windows subset.
- [x] Run isolated iPad Checks suites: reliability, reader, catalog-synthetic, appearance, SMIL and plain EPUB all passed.
- [x] Run offline synthetic Storyteller position and synchronization fixtures. No server position write was attempted.
- [x] Obtain fresh consistent ordinary-reader backups before each in-place upgrade, covering Documents, preferences, application support and transfer state (six files, approximately 1.236 GB each).
- [x] Rehearse restoration on independent host copies: two SQLite databases, 346 rows on the first update, 367 on cache r2 and 372 on cache r3, two reopens each, all six files and publication digest verified.
- [x] Install cache-budget candidates into isolated Checks and verify physical-device launch. The separate local-Keychain and bounded-cache reader candidates were upgraded in place after their own backup/rehearsal gates. Earlier candidates supplied first- and final-page screenshots and sufficient final-page ink checks; no new screenshot is claimed for the cache-budget candidate.
- [x] Repeat synthetic physical-device acceptance on the caption retry candidate: native worker first-section render 3.305 seconds cold and 0.117 seconds prepared; transfer rate 35.17 Mbps, one selected lane, 21 requests and zero retries. Independent disk verification took 3.183 seconds afterward. Visible UIKit presentation latency remains unmeasured.
- **Deferred.** Measure ordinary Moby Dick cold/prepared open, adjacent navigation and memory; a current authenticated session is required.
- [x] Update user guide, transfer guide, verification, source-package instructions, remote validation and implementation-plan cross-reference.
- [x] The previous caption source archive was exported from a clean committed tree and verified.
- [x] Export the verified cache-budget r3 source from a clean committed tree; 422 payload files plus two metadata files, ZIP CRC, commit marker and every payload SHA-256 verified. Subsequent sync-policy development is not included in this deployed-candidate archive.
- [ ] Produce release manifest and SHA-256 sums; retain the prior release and verified rollback artifacts.
- [x] Upgrade ordinary Minstrel Text in place with the local-Keychain candidate after the fresh backup and restore rehearsal; the bounded-cache r2 candidate was subsequently upgraded in place after a second backup/rehearsal.
- [x] Re-verify ordinary app identity, normal startup, publication bytes, reading/listening fields, databases and preferences after both the local-Keychain and bounded-cache r2 updates. The atomic range-summary r3 follow-up has also passed installation and preservation review.
- [x] Capture a new complete backup and rehearse restore before installing the cache-budget reader candidate (six files, 1,236,155,730 bytes; two databases, 367 rows, two reopens).
- [x] Install the cache-budget reader candidate in place. Normal startup rendered 31,957 characters / 492 lines with zero audio-session activation; complete postlaunch data was reviewed. The strict comparison flagged only RBLastPublicationPath relocation, independently verified against the identical publication bytes and current app container.
- [x] Install the follow-up atomic range-summary reader build after a fresh six-file backup (1,236,155,728 bytes), independent two-database restore rehearsal (372 rows, two reopens), normal startup and postlaunch preservation review. Its Checks counterpart passed reader and reliability on the physical iPad.

## Current execution notes

- The caption retry candidate is identified by the exact reader/Checks digests in [VERIFICATION.md](VERIFICATION.md) and [sanitized evidence](tests/evidence/0.40-caption-retry.json). Both still advertise 0.39.1/build 41. The full Linux host runner passed 24 C suites and 111 Python tests. Both signed and unsigned IPAs reproduced across two fresh staging paths, with 201 reader and 203 Checks objects identical; delivery verification passed.
- The exact Checks candidate passed reader and reliability on iPad2,6/iOS 6.1.3. All seven caption word-joiner checks, expanded background preview, compact foreground adoption and queued-warmup cancellation passed. Raw U+2060 added 32 points at 32-point type in Libron, Georgia and Palatino; the iOS 6 presentation mapping had zero advance in all four fonts. Helvetica already handled the original character without added width. These are native layout and source/selection checks, not new screenshot or manual gesture evidence.
- The fresh synthetic Wi-Fi retry downloaded, fsynced and independently re-read 84,094,247 bytes with the expected SHA-256. It used 21 transfer requests, zero retries and one selected lane after sampling all three options. The transfer rate was 35.17 Mbps; the subsequent disk reread took 3.183 seconds. Native worker first render took 3.305 seconds cold and 0.117 seconds from a prepared preview. Visible UIKit presentation latency and live Moby Dick performance were not measured. The temporary server exited successfully and its listener was confirmed absent. No fault was injected in this run.
- The paired iPad was directly recognized by Windows Mobile Hotspot after reconnection. Dynamic pairing and normal TLS verification remained enabled. The earlier exact health probe passed HTTP 200/57 bytes without trust changes.
- Earlier candidates passed catalog-synthetic, appearance, SMIL and plain EPUB and supplied the opening/final-page screenshots. Those results remain historical. The 31 synthetic fixtures were digest-verified and reused unchanged. Earlier Windows verification passed 14 MinGW C suites; 100 Python cases ran, with 99 passed and one skipped. Eleven additional cases lacked Windows libxml2 headers and passed in the full Linux runner.
- The initial unsigned Keychain candidate returned -25308 and the Security service reported missing-entitlement markers. The local app-only identity fixed the issue: all four accessibility probes and actual isolated add/read/update/delete passed; a synthetic session survived distinct process IDs and was removed. The ordinary reader uses its own stable private group. No Apple profile, shared group or system security change was used.
- The local-Keychain ordinary-reader candidate was installed after a fresh snapshot and host restore rehearsal. A subsequent cache-budget candidate was also upgraded in place after a second fresh six-file backup and independent restore rehearsal (1,236,155,730 bytes, two SQLite databases, 367 rows, two reopens). Its normal startup rendered 31,957 characters / 492 lines with zero audio activation. Postlaunch review confirmed only RBLastPublicationPath relocation to the new app container; publication bytes, reading/listening fields, databases and all other preference values were preserved.
- Both ordinary reader and isolated Checks cache-budget r3 candidates are installed separately. The ordinary reader passed its fresh backup/restore gate and postlaunch preservation review. No live Moby Dick network measurement, personal publication transfer or server position write occurred. A real Storyteller sign-in and explicit Remember this iPad selection remain the account-level acceptance gate. Other unchecked 0.40 workstreams are not accepted by these candidates.

- Local Keychain acceptance on 14 December 2026: isolated reader and cold seed/restore passed with local app-only entitlements. Default, WhenUnlocked, WhenUnlockedThisDeviceOnly and AfterFirstUnlockThisDeviceOnly probes all succeeded. No real account or system security change was involved. Host 24 C / 235 Python and matching delivery checks passed; see [0.40-local-keychain.json](tests/evidence/0.40-local-keychain.json). The ordinary candidate is separate from pending cache work.

- 14 December 2026 cache-budget candidate: Linux passed 24 native C suites and 235 Python cases with warnings as errors. Windows MinGW passed 14 C suites and 222 Python cases (218 passed, four skipped); 11 libxml2-dependent cases were unavailable due missing Windows development headers. Reader (201 objects) and Checks (203 objects) builds reproduced across two staging paths. Physical Checks r3 reader/reliability suites passed all four cache assertions. The ordinary reader r3 atomic range-summary follow-up is installed, reproducible and preserved; strict comparison found only the independently verified container-path relocation. See tests/evidence/0.40-cache-budget.json.

- Bounded-cache acceptance on 14 December 2026: 64 MiB / 64-file materialized LRU, two 64 MiB audio slots, 128 MiB free-space reserve, active-audio protection, and adaptive 1/2/3 range scheduling passed the isolated iPad Checks reader suite. Full cache saturation and actual OS memory-warning/background stress remain pending. See [cache evidence](tests/evidence/0.40-cache-budget.json).

- The cache-r3 development source archive is MinstrelText-0.40-source-6ff16c95af7e.zip (1,943,400 bytes; SHA-256 6c227ba665fd67008694b6b25fd2ed17bac23ca51c9e39a2ab4bdde8fb549db4). The external manifest records both exact verified IPA digests. The next sync-policy increment is separate, host-only development; no further ordinary reader installation or live position write occurred.

- Synchronization journal increment: 25 Linux C suites / 236 Python cases passed. Native Checks journal-seed, journal-restore (distinct process and mailbox sessions, SQLite 3.7.13) and reader suites passed. The storage API is not yet wired to live transport or the ordinary reader; see tests/evidence/0.40-sync-journal.json.

- Narration gaps, 25 December 2026: Play is available on a cover or other untimed page before any listening place exists, and starts the next narrated section. Automatic narration now continues past untimed linear sections instead of stopping there; it still stops at the text after the last narrated section. Malformed, empty or out-of-range clip times lose only their own audio, while missing or undeclared resources still reject the book. The new `gaps` suite passed 13/13 on the iPad, and `smil`, `reliability`, `reader`, `p0`, `listening`, `playback`, `library`, `plain`, `appearance` and `catalog-synthetic` passed on the same Checks build (SHA-256 6f804a78dc7519bb517e2db93b5d8d732c160bed81b36e6bdffdd1a73ff150fe). Host C and Python suites passed. All of this used synthetic books with muted audio. The ordinary reader was then upgraded in place from the cache-budget r3 build (SHA-256 825d04051dd80c1373b0d603d6ac296f74b9a4c9c62d0953be262b58fc84d27e) after a fresh 10-file, 3,570,101,440-byte backup and host restore rehearsal. Every durable file matched after installation. A normal launch rendered with no audio-session activation, and existing reading positions were unchanged. The saved last-book path still pointed to the previous app container, so the first launch opened the first library book instead.

- Last open book, 25 December 2026: a saved book path from an earlier app container is now matched by file name in the current Documents folder, so an in-place update no longer loses it. Reading places, study records and completion were already keyed by file identity and are unaffected. `reliability` (including five saved-path checks), `gaps`, `library` and `reader` passed on Checks SHA-256 cd166149a19cf59c83706994453ec77cda4499713968ee37a268a77473566a12. The ordinary reader was upgraded in place to SHA-256 7092ce1b31c0f167232a8d02347849546de0b895cb4466d7d36aed291345b4a5 after a fresh backup and host restore rehearsal; all 10 durable files matched and earlier reading places were unchanged after launch. That launch reopened the last book, but it was also the first library book, so it does not by itself distinguish the fix from the previous fallback.

- Interface icons, 25 December 2026: every icon now comes from Tabler Icons v3.62.0 (MIT), generated into `RBIconPaths.h`. Lucide, Phosphor and Material Symbols were compared at 24 pixels on a 1x display; see `icons/README.md`. Sleep is a moon that fills and shows the remaining time while a timer runs. Follow is a target with a solid center when on and an empty ring when off. Both keep their VoiceOver labels and values. Reading tools entries no longer share unrelated icons. The dock and menu were reviewed in system screenshots on the iPad mini in light and night themes. The ordinary reader was then upgraded in place to SHA-256 e028d38bfbe1b8f239a89fe658ee396429ed3eaad4139c619ca818cb7915f8e1 after a fresh backup and host restore rehearsal. All 10 durable files matched, earlier reading places were unchanged after launch, and a system screenshot confirmed the new toolbar and dock.
