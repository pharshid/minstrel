# Minstrel Text 0.26 — persistent standalone audio and interface refinements

| Release field | Candidate value |
| --- | --- |
| Date | 10 December 2026 |
| Target | iPad mini 1 / iPad2,6, ARMv7, iOS 8.4.1 |
| Application | Version 0.26, build 26 |
| Branch | `ios8-modernization` |
| Starting revision | `9e94551` — installed 0.25 release |
| Candidate status | <escape>0.26/build 26</escape> installed in the ordinary app; automated release gates passed; source package prepared |
| Recorded ordinary installation | 0.26/build 26, upgraded in place from 0.25 |

**Automated acceptance is complete for the recorded scope.** The ordinary app is installed at 0.26/build 26. All ten EPUB regression gates, both observation-only previews, ordinary launch checks, and validation cleanup passed on the frozen executable. The schema-5 reading database remained byte-identical immediately after installation, and all stored rows remained preserved across subsequent launches. See the [sanitized device evidence](tests/evidence/0.26-device-results.json). The previous [0.25 results](MILESTONE-0.25.md) remain historical and are not counted as fresh 0.26 acceptance.

## Why this change is needed

Standalone audio was tied to the player screen, so returning to the library or leaving the app stopped listening. Archived tracks also needed to retain their extracted file while the decoder or metadata reader still used it. Moving playback into an application-owned session allows the reader to browse or read while listening and makes ownership of the audio session, system media controls and ABZ file lease explicit.

The interface pass addresses concrete issues in the accepted 0.25 screens: cover sizes changed between selected and unselected library rows, short titles reserved two lines, text-only books showed a redundant listening row, compact transport labels obscured their different destinations, and captions repeated the chapter heading. The changes preserve the established reading/listening model and direct text selection.

## Standalone playback implementation

`RBStandaloneAudioSession` owns the selected decoder, source identity, saved position/rate, metadata, chapter list, sleep policy and file lease. `RBAudiobooks` displays and controls that session. Back, Done and screen dismissal preserve the selected session; **Close audio** explicitly stops and releases it. Reentry is available through **More → Now playing**, **Library → Sources → Now playing**, and the Audiobooks browser.

| Behavior | Implemented scope |
| --- | --- |
| Local formats | MP3/M4B files plus one explicitly selected supported ABZ track, using the system decoder. Actual codec acceptance requires physical fixtures. |
| Opening and reentry | Opening a new item remains paused; reopening the same valid item reuses its current player. Selecting another item saves/stops the former item. |
| Transport | Play/Pause, source-time slider, −15/+30-second skips, 0.5–2× rate, embedded chapter selection and separate resume state. |
| Background lifecycle | Playback is not stopped merely because the player screen disappears or the application backgrounds. Background/return handlers save and refresh state. |
| System media | The existing single remote-command registration routes to the current owner; Now Playing describes that owner and its source-time position. |
| Sleep | Countdown includes pauses, or stop at the end of the selected track. Deadline checks use wall and monotonic clocks. Changing items, closing or yielding ownership cancels the standalone timer. |
| Interruptions | Pause on interruption; resume only with the system's permitted-resume flag and retained intent. Explicit user actions or ownership changes cancel automatic resume. |
| Route loss and reset | Output loss pauses for explicit recovery. A media-services reset recreates the decoder at its live or pending position and leaves it paused. |
| Retry | A failed load retains its pending resume position when a decoder has not yet been created. |

Browsing Audiobooks does not pause EPUB narration. Explicit standalone Play pauses the EPUB backend, including pending playback/resume intent. Explicit EPUB Play yields standalone ownership without discarding its saved location. Ordinary EPUB failure, text-only rendering and untimed transitions preserve shared media metadata when standalone audio is the owner.

The player view retains navigation items and empty-state labels across timer updates instead of replacing accessible elements every second. Source-time updates do not repeatedly rebuild the chapter list unless the current chapter or loaded metadata changes.

Sources: [RBStandaloneAudioSession.h](RBStandaloneAudioSession.h), [RBStandaloneAudioSession.m](RBStandaloneAudioSession.m), [RBAudiobooks.m](RBAudiobooks.m), [RBMediaControls.m](RBMediaControls.m), [RBAudioSessionCoordinator.m](RBAudioSessionCoordinator.m), and [main.m](main.m).

## ABZ lease lifetime and explicit track selection

The existing bounded archive model remains: one extracted member, at most 128 MiB, with normal CRC/length checks and source identity validation. The application session retains that lease after leaving the player screen. Retiring a track waits for both the player and outstanding metadata work before releasing its temporary directory. A close completion queues the next selected extraction after release on the serial archive worker. Generation checks prevent stale preparation from opening a player after cancellation or navigation.

A newly selected track does not autoplay. Returning to the same current track reopens its controls without rebuilding a valid player. Finishing a track does not select or play another track. **Automatic ABZ sequencing, gapless cross-track playback and a whole-archive timeline are not implemented.** The background capability applies to the selected track.

Sources: [RBABZController.m](RBABZController.m), [RBABZArchive.m](RBABZArchive.m), and [ABZ.md](ABZ.md).

## Focused interface refinements

| Surface | Change and purpose |
| --- | --- |
| Library covers | Size is based on the full row width, so a checkmark or disclosure accessory cannot change the cover size. |
| Library row density | Actual title/content height determines the row; empty author/metadata fields and unused listening UI are omitted. Narrated books retain separate reading and listening progress. |
| Library accessibility | The accessible description includes nonempty displayed fields; width, Dynamic Type and Bold Text changes refresh row measurements. |
| Compact playback | **Reading place** and **Resume audio** retain their complete meaning using two-line labels inside the existing touch targets. |
| Captions context | The header does not repeat the chapter subtitle already supplied by the captions view; the book title remains centered in its header area. |
| Standalone reentry | Now playing provides a visible route back to retained audio controls; Close audio states the stopping action explicitly. |

The existing inline selection crash fix, Copy/Define/Highlight and explicit Listen from here remain. Captions still display verified prerecorded EPUB fragments; this change adds no transcript generation, TTS, inferred timing or audio-only captions.

Sources: [RBLibraryController.m](RBLibraryController.m), [RBPlaybackControls.m](RBPlaybackControls.m), [RBCaptionsView.m](RBCaptionsView.m), and [main.m](main.m). The [0.25 design research](UI-UX-OVERHAUL-RESEARCH.md) remains the design rationale rather than a new acceptance result.

## Validation implemented for this candidate

The new [RBAudiobookValidation](RBAudiobookValidation.m) harness uses the isolated validation bundle, generated synthetic media and a separate reader-test database. Its fixture generator, [make-audiobook-fixtures.py](tests/make-audiobook-fixtures.py), creates MP3, chaptered M4B, a two-track ABZ and the synchronized `Minstrel-audiobook-handoff.epub`, with codec metadata and SHA-256 receipts.

The default `--verify-native-audiobook --audiobook-format=mp3|m4b|abz` workflow exercises selected-session loading, source-time seek and rate, view dismissal/reentry, saved position/rate after closing and reopening a decoder in the same process, notification-driven interruption/route/reset policy, media command handlers and final source/lease cleanup. MP3 also exercises real countdown expiry and decoder track-end sleep. Reports are `Documents/native-audiobook-progress.plist` and `Documents/native-audiobook-result.plist`, with run and process identities; copy them before the next launch replaces the common files.

`--audiobook-background` adds an actual background phase and return in the same process. Wait for `readyForBackground`, background the app, then wait for `readyForForeground` before returning. The default interval is 60 seconds; the bounded diagnostic override is `--audiobook-background-seconds=N` for 12–90 seconds. Receipts record elapsed time, source advance and process identity. The harness does not use a background-task extension.

### EPUB ownership and bounded system metadata acknowledgement

`--audiobook-handoff` is an MP3-only addition. It requires `Minstrel-audiobook-handoff.epub` from the audiobook generator and `Minstrel-reader-fixture.epub` from [make-reader-fixture.py](tests/make-reader-fixture.py) in the fixture directory. It exercises browsing a plain and synchronized EPUB while standalone playback retains ownership, explicit Play in both directions, canceled interruption-resume intent, and preservation of the independent reading anchor with Follow pages disabled. It can be combined with the real background gate.

During the resumed standalone → timed EPUB opening step, the iOS 8 system metadata getter can briefly lag a correct application publication. The harness requires correct active app metadata immediately after Play, then checks actual decoder playback, standalone ownership and app-published title/duration/rate on every sampled handoff tick. Only the system getter has a **three-second acknowledgement bound**, and it must reach strict expected title/duration/rate equality. The harness performs no test-only republication. `metadataReceipts` retain expected values, the exact app-sent dictionary (`appPublished`), the system getter (`published`), playback/ownership and elapsed time. The immediate resume receipt and first/final acknowledgement times distinguish application state from system acknowledgement.

### Separate-launch persistence contract

`--audiobook-persistence=seed|restore` provides a separate short gate for each of MP3, M4B and ABZ. Pair it with `--verify-native-audiobook --audiobook-format=<format>`; do not combine persistence mode with background or handoff. The default decoder reopen remains a same-process check.

Seed opens the production screen, clears and synchronizes only the selected synthetic offset/rate keys, seeks to 8 seconds, sets 1.25×, and stays paused. It invokes the production termination persistence handler synthetically, closes the decoder and source lease, and preserves those exact keys. A successful seed writes `native-audiobook-persistence-<format>-seed.plist` and a common result with `ok = true` and `readyForProcessTermination = true`. Direct-file keys are `RBAudiobookValidation/Persistence/v1/<format>`; ABZ uses its production archive/member key.

The host preserves the seed receipts, terminates that process and launches restore without reinstalling the bundle or replacing the fixture. Restore requires different process and audio-session IDs and a receipt matching the bundle/build, fixture stat identity and exact resume key. It captures preferences before player loading, verifies 8 ± 0.2 seconds, 1.25× and no autoplay without seek/rate mutation, then closes and removes/synchronizes the test keys. Successful restore requires `ok`, `processRelaunchTested` and check `persistencePreferenceCleanupSynchronized`; the result embeds the seed receipt, pre-load preferences, observed playback state and cleanup keys. Seed alone never claims a relaunch pass. Device reboot persistence remains a separate requirement.

Evidence categories must remain distinct:

- Native programmatic actions exercise production code on the device but do not establish physical finger gestures or VoiceOver speech.
- Direct route/interruption notifications and media handler calls are synthetic policy checks. Physical accessories, lock-screen delivery and competing audio sessions require separate evidence.
- Closing and reopening a decoder within one process checks saved state at that boundary. The seed/restore pair additionally checks a real new process after a synthetic production persistence flush; it does not include a device reboot.
- App metadata publication and bounded system API readback are distinct from observing the physical lock-screen display or accessory controls.
- A bounded background cycle establishes that interval only; it is not an endurance measurement.
- The isolated validation app does not establish ordinary-app deployment or preservation of the user's database.

See [AUDIOBOOKS.md](AUDIOBOOKS.md) for fixture generation, exact launch sequences and receipt fields. These paragraphs describe validation methods and add no acceptance result. Reader/library regression checks and actual system screenshots remain necessary for the interface changes.

## Candidate acceptance record

| Gate | Current result | Evidence to record |
| --- | --- | --- |
| Final host regression suites | Passed | Twelve C suites plus two offline OPDS Python tests; warnings treated as errors |
| Final ARMv7 ordinary and validation builds | Passed | 159 native sources/objects per build, version 0.26/build 26 |
| Reproducibility | Passed | All 159 objects and signed/unsigned ordinary IPAs matched across two fresh staging roots |
| Ordinary/validation executable correspondence | Passed | Both executable SHA-256 values are `4d8d1c44b28dc87f16e54193acb578c61625797c14a67644f978fe5ea1f0a94a` |
| Native reader and nested UI groups | Passed | Reader 97/97; captions 26/26; controls 26/26; secondary UI 11/11; appearance 29/29; catalog 40/40 |
| Library, player, selection and captions previews | Passed | Actual iPad system screenshots captured in two observation-only runs; hashes and run IDs are in the evidence record |
| MP3 standalone playback and lifecycle | Passed | 75/75 checks, including explicit EPUB handoffs, countdown expiry and natural track-end sleep |
| M4B playback, chapter markers and lifecycle | Passed | 49/49 checks; all three embedded chapters loaded using the available `und` locale fallback |
| ABZ selected-track playback/lease cleanup | Passed | 50/50 checks; extracted source retained through playback and released after Close audio; archive preserved |
| Real background/foreground continuity | Passed | MP3 64.309 s, M4B 65.448 s, ABZ 63.936 s, with source advance and return to each original process |
| Separate-process audiobook persistence | Passed | MP3 seed/restore 21/21 and 23/23; M4B 22/22 and 24/24; ABZ 22/22 and 24/24; each restored 8 s at 1.25×, paused |
| EPUB ↔ standalone ownership | Passed | MP3 handoff gate preserved the independent reading anchor and required correct app metadata plus bounded system acknowledgement |
| Existing EPUB playback regressions | Passed | All ten gates passed across AVAudioEngine and AVAudioPlayer: P0, listening policy, transitions, prepared resources and lifecycle; both lifecycle runs returned to the same process after a 60+ second background interval |
| Ordinary-app pre-upgrade data backup | Passed | Fresh schema-5 database export, integrity OK, 40,960 bytes and three reading-position rows |
| Ordinary-app upgrade | Passed | Installed 0.26/build 26 from the 1,271,177-byte signed IPA; SHA-256 `9c8aeb33dde81c2ba42b3eba9235035cd71fcd7b3a6966808475d5bbacf0c1bd`; database byte identity and all stored rows preserved immediately after installation |
| Ordinary post-upgrade launch/data comparison | Passed | Two distinct normal launches, 3.574 s and 2.978 s to ready; started paused; schema-5 row content preserved except normal update timestamps |
| Temporary validation-app/fixture cleanup | Passed | Isolated validation bundle removed; ordinary 0.26 remained installed; 4/4 cleanup assertions passed |
| Source package delivery | Passed | Deterministic source archive and complete handoff bundle exported from the committed revision; hashes in release manifest |

The acceptance record is limited to the exact executable digest and the automated scopes stated above. Earlier failed harness attempts are documented in the sanitized investigation record; they are not counted as passing runs.

## Remaining limits

Physical lock-screen/accessory input, real interruption delivery, manual gestures, VoiceOver, prolonged listening and device-reboot restoration remain untested. The observed background intervals and separate-process restores establish only their recorded scopes. The player implementation does not imply a full accessibility or ergonomics certification. Standalone audio still has no generated transcript or automatic ABZ sequence. Live redesigned Storyteller controls and usable Keychain session persistence remain separate unresolved work. The target and distribution constraints remain ARMv7, iOS 8 and the existing development-signing environment.
