# Local ABZ audiobooks

**Current implementation: installed development version 0.26, build 26.** Fresh isolated-device ABZ playback/lease checks passed 50/50, including a real 63.936-second background interval and return to the original process. Separate seed/restore runs also restored the selected track at 8 seconds and 1.25×, paused, in a different process. [MILESTONE-0.26.md](MILESTONE-0.26.md) records those scoped results and the overall acceptance still in progress. Earlier archive-only results remain historical evidence.

The Library → Sources → Audiobooks browser includes local `.abz` files alongside MP3 and M4B files from Downloads and app Documents. Opening an archive shows its track list. Selecting a supported track prepares that one file and opens the existing audio player; the user then taps **Play**. Opening an archive or a track never starts playback automatically.

## Ordering and supported tracks

A UTF-8 M3U/M3U8 playlist, when present, supplies track order and optional `EXTINF` titles. UTF-8 BOM, LF/CRLF, relative subdirectories and paths that go up to another directory within the archive are supported. Absolute paths, URL schemes, drive paths, control bytes and paths escaping the archive root are excluded. Playlist paths are treated as filenames, not percent-decoded URLs. If several playlists exist, the first in deterministic numeric filename order is used and the UI reports that choice.

Without a playlist, known audio filenames are sorted numerically (`Track2` before `Track10`) with deterministic byte/case tie breaks, independent of the device locale. Missing playlist members and unsupported audio types remain visible with an explanation. MP3, M4B/M4A, AAC, WAV, AIF/AIFF and CAF filename types may be opened; actual codec support is determined by the system audio player. Listed FLAC, Ogg, Opus and WMA tracks are marked unsupported. An invalid or oversized playlist produces an error instead of silently substituting another order.

## File ownership and resume

`RBABZArchive` owns an indexed `RBArchiveService` on the serial `RBABZWorker` queue. Only the selected audio member is extracted, in 64 KiB streaming chunks through the existing CRC/length-checked extraction API. Audio is never expanded into an `NSData` object or extracted as a whole archive.

There is one active ABZ cache lease. The selected file is limited to 128 MiB; failed, canceled and obsolete preparations remove their temporary directory. The application-owned `RBStandaloneAudioSession` retains the selected player and its file lease independently of `RBAudiobooks` or the archive screen. Returning to the track list or dismissing the browser therefore does not stop or delete an active track.

**Close audio** saves and stops the selected item. Selecting a different track also closes the old item without autoplaying the replacement. Its lease is released only after the player and all outstanding metadata readers have finished. The close completion queues the next extraction after lease release on `RBABZWorker`, preserving the one-active-track rule. Generation checks prevent canceled or stale preparation from opening another player. Reopening the exact selected track reuses its live session when its source identity remains valid. Stale ABZ session folders are cleaned before the next extraction. The archive service also preserves its 64 MiB free-space reserve.

Resume and speed are stored under the stable archive identity plus member path. The stable identity excludes the boot-specific mount device number and does not include the temporary extraction path or inode. Separately, current source and extracted-file identities are checked during loading and before each Play. These stat fingerprints detect ordinary file replacement or modification; they are local identities, not authentication.

Playback uses the same persistent standalone session as MP3/M4B files: a source-time seek slider, 15-second backward and 30-second forward skips, speed, embedded chapter navigation, countdown/end-of-track sleep, interruption/route handling, and explicit ownership arbitration with EPUB narration. **More → Now playing**, **Library → Sources → Now playing**, and the Audiobooks browser reopen its controls without restarting the decoder. Background playback and shared Now Playing/remote-command integration are implemented. The recorded 0.26 ABZ fixture run observed an actual background/return cycle; physical lock-screen/accessory delivery, real interruptions and longer playback remain separate acceptance work.

The archive remains an explicitly selected track list. Finishing a track does not start another. Automatic playlist progression, gapless cross-track playback and a whole-archive timeline are not implemented.

## Bounds and cancellation

- Local browser: up to 500 M4B/MP3/ABZ files.
- Archive directory: the shared service limit of 20,000 entries.
- Track list: up to 2,000 playlist entries or candidate audio members.
- Playlist metadata: at most 256 KiB of valid UTF-8; paths at most 4,096 bytes and playlist titles at most 1,024 UTF-8 bytes.
- Selected audio/cache: one leased member, at most 128 MiB.

Leaving the archive or backgrounding it cancels a pending selection, while a previously loaded active session retains its playback state. Extraction itself is bounded and synchronous on its worker; an already-running extraction finishes before cleanup rather than being interrupted mid-write. Request generations prevent stale work from opening a player. A newly selected track remains paused until an explicit Play action passes the identity checks.

## Verification

Portable playlist, natural-order, Unicode, path resolution and budget tests:

```sh
cc -std=c99 -O2 -Wall -Wextra -Werror \
  tools/ios8/full-native/RBABZPlaylist.c \
  tools/ios8/full-native/tests/test-abz-playlist.c \
  -o /tmp/minstrel-abz-playlist
/tmp/minstrel-abz-playlist
```

The same suite has passed with AddressSanitizer and UndefinedBehaviorSanitizer.

Generate the five small native fixtures:

```sh
python3 tools/ios8/full-native/tests/make-abz-fixtures.py --output /tmp/minstrel-abz-fixtures
```

Copy the five generated `Minstrel-abz-*.abz` files to app Documents and launch with `--verify-native-abz`. This dedicated action skips ordinary EPUB startup and the user’s reading database/preferences, and writes `Documents/native-abz-result.plist`. Missing fixtures produce an explicit failed report.

`RBRunABZValidation(directory)` in `RBABZValidation.h` consumes those fixtures. Call it from the main thread or another worker, not from `RBABZWorker` itself. It checks playlist order/Unicode, missing and unsupported rows, numeric fallback, extraction of just the selected member, live lease protection, no autoplay, stable resume keys across fresh cache files, source replacement, cancellation, CRC failure cleanup, playlist limits and empty audio rejection. Its result is a property-list-compatible dictionary containing `ok`, `runID` and individual checks.

The [0.25 milestone](MILESTONE-0.25.md) records 13/13 physical archive assertions for its artifact. That archive result does not establish 0.26 playback lifecycle behavior. The new synthetic codec/playback fixtures in `tests/make-audiobook-fixtures.py` and `RBAudiobookValidation` separately exercise the application-owned session, view dismissal/reentry, saved position/rate, pending metadata cleanup, shared media commands and an optional actual background/return interval. See [AUDIOBOOKS.md](AUDIOBOOKS.md) for the invocation and report scope.

For 0.26, the selected-track playback/lease run passed 50/50 checks and observed 63.936 seconds of actual background playback. The ABZ seed and restore gates passed 22/22 and 24/24 respectively, using the production stable archive/member resume key and a new process for restore. These receipts establish the tested fixture, lifecycle interval and process boundary. Manual track selection, physical accessory delivery, real competing-session interruptions, device-reboot restoration, longer playback, and representative memory/disk acceptance remain open. The remaining EPUB regressions and ordinary-app normal launches/previews are tracked separately in the milestone.
