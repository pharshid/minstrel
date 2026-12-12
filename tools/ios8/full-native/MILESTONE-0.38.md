# Minstrel Text 0.38 · build 39

Development candidate for iPad mini 1 (iPad2,6) on iOS 6.1.3. The classic ARMv7 build is now the default. The [implementation checklist](IMPLEMENTATION-PLAN.md) tracks all 27 original requests, including cancellations and outstanding acceptance work. The [user guide](USER-GUIDE.md) covers the reading controls.

## What changed

* Use the native library to preview contents, covers, reading progress and illustrations. Jump to the source, collect illustrations, share previews or save up to eight verified JPEG, PNG or GIF originals in Documents. See [MP3 tags and positions](ID3-AND-ANCHORS.md).
* Select text to define a word, save vocabulary, highlight, take notes, share or confirm a web search. [Find](FULL-TEXT-SEARCH.md) can continue through multiple batches. [Study tools](STUDY.md) support import preview, review and duplicate detection.
* [Import fonts and edit per-book CSS](CUSTOM-CSS.md) with a reversible preview. Use an optional PO language pack, a skippable walkthrough and offline help.
* Open [supported EPUBs](EPUB-PROFILE.md), including a limited fixed-page profile and two-pane workspace. The reader keeps separate manual and listening positions. The ordinary reader handles narration.
* [Download](TRANSFERS-AND-STREAMS.md) through a public link or supported OPDS catalog, pause or resume in the foreground, or stream an eligible public MP3 or M4B. [Back up](BACKUP-AND-RESTORE.md) locally or to a personal WebDAV server and review changes before applying them.

The packages use native iOS code. They contain no JavaScript engine, Cordova runtime or browser renderer. The native builder still uses two standalone MiniZip C files from a historical source directory. Android and browser work was canceled.

## Installation and verification

Automated tests ran in **Minstrel Checks** with its own bundle identifier. Its Documents directory was backed up before each upgrade. A separate inventory found no ordinary Minstrel Text app on the paired iPad. After a verified backup of 260 files from Checks, the regular reader was installed as a new application and its version confirmed. There was no existing reader library to migrate. The [remote validation guide](REMOTE-VALIDATION.md) describes the two mechanisms used on the paired iPad. Developer services launched Checks, then a File Sharing mailbox handled foreground requests. The validation client verified request identities, sessions and report digests.

| Package | Bytes | SHA-256 |
| --- | ---: | --- |
| Reader | 2,248,020 | `cc1eecaa10ef83ab1855eae5e2cef73c5e5b4c64084995559a205e82f9db2074` |
| Checks | 2,298,495 | `ec424e77b96ac268b1808b636fd23d9f4a39090586ba49b055cf04396679980d` |

Both host runs passed 21 C suites, 83 Python tests and SQLite recovery. The second run enabled AddressSanitizer and UndefinedBehaviorSanitizer for host C code. Independent builds matched all 191 reader and 193 Checks objects and both unsigned and signed IPA pairs. [Delivery checks](tests/verify-ios6-delivery.py) verified the deployment target, ARMv7 packages, resource separation and 786 translation keys. These are development packages for compatible devices. Distribution signing and migration of a personal library on this OS remain untested.

## iOS 6.1.3 results

The [device evidence](tests/evidence/0.38-device-results.json) accounts for 59 entries. **35 automated checks passed**, 13 views were captured and reviewed, one legacy local reference was unavailable, and ten entries were excluded. Four require the iOS 8 playback backend, two require hands-on observations, and three require separate Storyteller test sessions. An earlier automatic approval review declined the remaining network diagnostic. The list records the individual reasons. The ordinary reader's interactive Storyteller sign-in and real-book transfer are separate from those validation suites.

The host matched 50 completed requests to reports in 10 app processes. Nine restart checks used distinct sessions. The synthetic reliability suite passed all 75 assertions. The 60-second and 180-second playback checks measured 60.02 and 180.07 seconds in the background. MP3, M4B and ABZ playback, their independent resume checks and player handoff were tested. The last handoff continued on the iPad after the terminal timeout. The host retrieved and verified its original request, session and report afterward. Its host elapsed time is unavailable. The temporary timer was removed after testing.

The synthetic catalog passed with the prior corpus and again with the current 31 documents. Only the missing-cover fixture needed an update to declare its viewport. The edition-specific legacy check needs an original in shared Downloads. It reported unavailable. The requested read-along was instead imported through the private Storyteller server's reference watcher for Wi-Fi acquisition. Server-side checks verified the archive CRCs, full-file digest, 145 spine entries and 137 timed sections. The registered read-along has 10,181 timed cues. This result is independent of the legacy local catalog test.

All 13 screen captures were reviewed. They cover the library, first, middle and last pages, selection, footnote, illustration, table, typography, continuous section transition, both dock themes and captions. The night title and times no longer have bright blocks behind them. The appearance panel shows its step controls. Inline table values have spaces between them and the detail panel labels each cell. The compact inline table still wraps, and some blue controls have low contrast on the dark page. A USB stall interrupted the initial screenshot batch after 11 captures. The two remaining captures were obtained separately after the connection recovered.

## Open acceptance work

* Test VoiceOver, actual touch gestures, interruption by hardware, rotation, memory pressure and sustained use with readers. Screenshot review cannot confirm these behaviors.
* Exercise live OPDS, streaming, WebDAV conflict recovery and Storyteller against authorized test services. The offline checks do not establish TLS compatibility, playback resilience on a poor connection, or two-client convergence.
* Extend fixed layout beyond the supported static profile, verify complex typography and portable fixed-page locations, and complete workspace integration with study and timed audio. Synchronized EPUB audio still relies on local files. Dynamic labels and full right-to-left layout remain incomplete.
* Keep the iOS 8 playback checks separate from the iOS 6 results. The iOS 8 compatibility path was outside this device run.

See [verification](VERIFICATION.md) for reproduction instructions and [source packaging](SOURCE-PACKAGE.md) for build inputs. The candidate includes generated fixtures. Original books, screenshots, account data, backup directories and raw device reports are excluded.
