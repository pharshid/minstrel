# Local audiobook playback

**Current implementation: installed development version 0.26, build 26.** The application-owned standalone session and revised player have fresh isolated-device MP3, M4B and ABZ playback, real background/return and separate-process persistence results. The scoped records appear below and in [MILESTONE-0.26.md](MILESTONE-0.26.md). Overall acceptance remains in progress; the remaining EPUB regressions and ordinary-app normal launches/previews are still pending.

## Open and return to an audiobook

**Library → Sources → Audiobooks** lists local MP3, M4B and [ABZ audiobook archives](ABZ.md) from Downloads and the app's Documents directory. Discovery shows at most 500 regular files. Opening a file does not start playback. Browsing the list does not pause EPUB narration.

The player belongs to `RBStandaloneAudioSession`, not its screen. Back or Done leaves the selected item and playback state intact. **More → Now playing**, **Library → Sources → Now playing**, or the Audiobooks browser's Now playing row returns to the same selected session. Reopening the same valid item preserves the live decoder. **Close audio** saves its position, stops playback and releases the item after outstanding metadata work finishes. Choosing a different standalone file stops the previous item and loads the replacement without autoplay.

Each audiobook has its own saved source-time position and speed. ABZ tracks retain their own position under the source archive identity and member path; changing a track remains an explicit action. Finishing a track does not start the next one. Automatic playlist progression, gapless cross-track playback and grouping loose files into a single book are not implemented.

## Controls

| Control | Behavior |
| --- | --- |
| Play / Pause | Explicitly start or pause the selected audiobook. Playing from a finished track starts it again. |
| Timeline | Seek within the selected file using its source duration. Dragging previews the position and commits once on release; cancellation restores the current clock. |
| Back / Forward | Skip 15 seconds backward or 30 seconds forward. |
| Playback speed | Choose 0.5–2×, with presets and fine adjustment. Time labels remain source time. |
| Chapters | Select one of up to 2,000 embedded chapter markers without changing whether audio is playing. |
| Sleep timer | Choose a countdown, including pauses, or stop at the end of the selected track. Off cancels the timer. |
| Close audio | Stop and release the selected item; leaving the screen alone does not close it. |

The player displays elapsed and remaining source time, loading/error feedback, and metadata supplied by the file. M4B chapter loading first requests preferred-language groups, then tries the asset's available chapter locales when that query is empty. The fallback is bounded to 32 locales and retains at most 2,000 chapters. The iOS 8 fixture exposes three chapters under locale `und`, which the preferred-language query alone did not return. Chapter metadata work stays off the main thread. The player does not generate a transcript. Read-along captions remain a separate feature for verified synchronized EPUB text.

## Playback ownership and lifecycle

Standalone and EPUB narration use the existing `RBAudioSessionCoordinator`. Explicit standalone Play first pauses EPUB playback, including pending autoplay or interruption resume. Explicit EPUB playback yields standalone ownership and keeps that audiobook paused at its place. Browsing either library does not acquire playback ownership. The root reader retains a single `RBMediaControls` registration and routes Play/Pause, toggle, skip and rate commands to the current owner. Now Playing metadata follows that same owner.

The application session implements playback through screen dismissal and application backgrounding. Entering the background saves position rather than pausing solely because the view disappeared. Positions and rates are also saved after seeking, rate changes and pauses, and periodically while playing. The recorded 0.26 fixture runs verified background/foreground continuity through real application-state transitions and return to each original process. The validation method requires those transitions; calling a lifecycle handler alone is not equivalent to observing the app in the background. Lock-screen buttons, headphone controls and long-duration behavior require their own physical acceptance.

An interruption begins by pausing and remembering whether the owning session intended to play. Automatic resumption is allowed only when the interruption ends with the system's resume option and no intervening user action or ownership transfer canceled that intent. Explicit Pause, seek, or a rate change cancels pending automatic resume. Losing an audio output pauses and requires explicit Play. After media services reset, the selected decoder reloads at its saved or pending source position and remains paused. Retry also retains the pending position when a previous load failed before producing a player.

Countdown sleep uses wall and monotonic deadlines. It is checked during playback and after foreground return, so suspension does not silently extend the deadline. The timer belongs to the selected standalone item and is canceled when changing items, closing audio or yielding playback ownership. The implementation does not claim that a sleep configuration persists across process termination.

## File identity and ownership

For standalone files, the position key uses directory name, filename, inode, size and modification time. ABZ tracks use stable source-archive identity plus member path, independent of temporary extraction paths. Replacing or modifying a file deliberately invalidates its saved identity. These stat fingerprints detect ordinary changes; they are not authentication. Physical reboot persistence still needs current-candidate evidence.

Identity is checked before and after metadata loading and before Play. Loading has a generation guard, so obsolete work cannot replace a newer selection. A retired item retains its file lease until its player and all metadata readers have released it. For ABZ, the subsequent extraction is queued after release on the archive worker. Caller-supplied source validation must be an immutable, thread-safe identity check; lease-release callbacks run on the main thread and can enqueue archive cleanup.

## Verification

The host regression runner includes `test-audiobook-time.c`, covering source-position bounds and slider mapping at zero, duration, beyond bounds and non-finite inputs. All 14 host suites and two-path reproducibility of 159 objects and signed/unsigned ordinary IPAs passed for 0.26. Device behavior is recorded separately:

| Synthetic format | Playback/lifecycle checks | Actual background interval | Fresh-process seed / restore checks |
| --- | --- | --- | --- |
| MP3 | 75/75, including EPUB handoffs and countdown/natural track-end sleep | 64.309 s | 21/21 and 23/23 |
| Chaptered M4B | 49/49, including three embedded chapters | 65.448 s | 22/22 and 24/24 |
| Selected ABZ track | 50/50, including extracted-file lease cleanup | 63.936 s | 22/22 and 24/24 |

All six seed/restore runs passed. Each restore used a different process from its matching seed and observed 8 seconds at 1.25×, paused, without issuing seek/rate changes before observation. The background runs returned to their original processes and recorded source-time advance. These bounded fixture results do not establish physical gestures, accessory delivery, endurance or reboot restoration. The milestone retains the exact artifact and report evidence.

Generate fresh, bounded synthetic codec fixtures using existing `ffmpeg` with AAC/libmp3lame and `ffprobe`:

```sh
python3 tools/ios8/full-native/tests/make-audiobook-fixtures.py \
  --output /absolute/path/to/fresh-audiobook-fixtures
```

The generator produces an MP3, a chaptered M4B, a two-track ABZ containing those files, the synchronized `Minstrel-audiobook-handoff.epub`, and `Minstrel-audiobook-fixtures.json` with sizes, SHA-256 values and codec metadata. It refuses to overwrite an existing fixture set. Copy the required synthetic fixtures to the isolated validation app's Documents directory, or select their directory with `--audiobook-fixtures=PATH`.

Run the isolated `local.dev.minstreltext.validation` bundle with the appropriate format:

```text
--verify-native-audiobook --audiobook-format=mp3
--verify-native-audiobook --audiobook-format=m4b
--verify-native-audiobook --audiobook-format=abz
```

Add `--audiobook-background` to require an actual background/foreground interval. The default interval is 60 seconds; `--audiobook-background-seconds=N` accepts a bounded 12–90 seconds. Wait for `readyForBackground` before backgrounding the app, and for `readyForForeground` before bringing the same process back. Record the observed process identities, elapsed time and source-time advance. The harness does not use a background task to extend its runtime artificially.

When automating launch with the legacy debugger, append `--audiobook-host-ready`. The harness waits in `awaiting-host-foreground` before loading or changing the selected session. After bringing the already launched process to the foreground, write `Documents/native-audiobook-host-ready.plist` with that progress report's `runID` string and `processID` integer. Only a matching receipt while the application is active starts the test; the wait is bounded to 30 seconds. This separates debugger startup transitions from the actual background test. Runs without the optional flag start normally.

The harness writes `Documents/native-audiobook-progress.plist` and `Documents/native-audiobook-result.plist`. Fresh run IDs, process IDs and timestamps distinguish results from earlier attempts. Copy each result before another launch replaces these common files. The harness uses synthetic media and a separate reader-test database. The default saved-state check closes the decoder and releases its source, then reopens it within the same process. This tests that reopen boundary; the separate seed/restore workflow below tests a fresh process. Synthetic route/interruption notifications and direct remote-command handler calls are labelled as such and do not demonstrate hardware delivery.

### EPUB ownership and metadata acknowledgement

Add `--audiobook-handoff` to the MP3 run to exercise the production EPUB/standalone ownership routes:

```text
--verify-native-audiobook --audiobook-format=mp3 --audiobook-handoff
```

This gate requires both `Minstrel-audiobook-handoff.epub`, produced by the audiobook generator, and `Minstrel-reader-fixture.epub` in the fixture directory. Generate the latter with the existing reader fixture generator:

```sh
python3 tools/ios8/full-native/tests/make-reader-fixture.py \
  /absolute/path/to/fresh-audiobook-fixtures/Minstrel-reader-fixture.epub
```

The gate opens a plain EPUB while standalone audio is playing and paused, then opens the synchronized EPUB without claiming audio ownership. It exercises explicit Play in both directions and cancellation of stale standalone interruption-resume intent. Follow pages is disabled for this test, so the recorded independent reading anchor must remain unchanged across the handoffs. `--audiobook-background` can be added to continue into the real background interval after these checks.

On the target iOS 8 device, `MPNowPlayingInfoCenter.nowPlayingInfo` readback can briefly retain the previous paused dictionary after the application has assigned correct playing metadata. The resumed standalone → timed EPUB opening step therefore allows **at most three seconds for system acknowledgement** of the expected title, duration and playback rate. The app must publish correct active metadata immediately after Play; every sampled handoff check still requires actual standalone playback, ownership and correct app-published metadata. The allowance applies only to system readback. The harness does not republish metadata to make the check pass.

`metadataReceipts` preserve `expected`, `appPublished` (the exact dictionary supplied by `RBMediaControls`), `published` (system getter), actual playback/ownership and elapsed time. `immediateStandaloneResumeReceipt` records the immediate post-Play state. `systemMetadataAcknowledgementLimitSeconds`, `systemMetadataFirstAcknowledgedAfterSeconds` and the final acknowledgement timing make the bound reviewable. These are publication and API-readback checks; physical lock-screen display and accessory delivery still require their own evidence.

### Fresh-process persistence

Run this short gate separately for each format. It cannot be combined with `--audiobook-background` or `--audiobook-handoff`. For MP3, the two launches are:

```text
--verify-native-audiobook --audiobook-format=mp3 --audiobook-persistence=seed
--verify-native-audiobook --audiobook-format=mp3 --audiobook-persistence=restore
```

Repeat with `--audiobook-format=m4b` and `--audiobook-format=abz`. Keep the same installed validation bundle/build and unchanged fixture files between the paired launches; do not reinstall or recopy the fixtures between seed and restore.

1. **Seed:** open the real player screen, clear and synchronize only its selected synthetic offset/rate preference keys, then seek to 8 seconds, set 1.25× and remain paused. Clearing first prevents a retry from passing on values left by an earlier seed. The harness invokes the production termination persistence handler synthetically to flush the new state, closes the decoder, and waits for source/ABZ lease release.
2. **Preserve the receipt:** wait for the seed result with `ok = true` and `readyForProcessTermination = true`. Copy that result and `Documents/native-audiobook-persistence-<format>-seed.plist`. Only the exact selected offset/rate keys remain for the next process. Direct files use `RBAudiobookValidation/Persistence/v1/<format>`; ABZ uses the production archive/member key.
3. **Relaunch:** the host terminates the completed seed process and launches restore. Restore requires a different PID and audio-session ID, plus a matching seed run, bundle/build and fixture identity. The receipt binds the fixture path, size, modification time and file number, the exact resume key, and the seeded position/rate.
4. **Restore and clean up:** capture preferences before loading, reopen through the production screen, and verify 8 ± 0.2 seconds, 1.25× and no autoplay without issuing seek/rate changes. Close the decoder and source, remove the selected test keys, and synchronize their removal. Require `ok = true`, `processRelaunchTested = true`, and check `persistencePreferenceCleanupSynchronized = true` in the restore result. Review the embedded `seedReceipt`, `restorePreferencesBeforeLoad`, observed position/rate, and removed preference keys.

Seed preparation leaves `processRelaunchTested = false`; only a successful restore in a different process sets it. The persistence flush notification is explicitly synthetic, while the host termination and subsequent process launch are real. Device reboot persistence is a separate acceptance requirement. The [native harness](RBAudiobookValidation.m) and [launch contract](RBAudiobookValidation.h) define the checks and receipt fields.

The recorded 0.26 fixture and separate-process checks passed within the scope above. Nine existing EPUB regression runs, ordinary-app normal-launch checks and final previews remain pending because of the legacy debugger's launch-observation issue; the EPUB P0 engine gate passed 35/35. Physical slider gestures, actual lock-screen/accessory controls, real interruptions, extended playback, and device-reboot restoration remain open. EPUB reading/listening anchors must retain their independent meanings throughout ownership transfers. The native OPDS browser can acquire supported MP3/M4B files; it does not stream them or download ABZ archives.
