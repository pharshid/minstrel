# Local ABZ audiobooks

The Audiobooks browser includes local `.abz` files alongside MP3 and M4B files from Downloads and app Documents. Opening an archive shows its track list. Selecting a supported track prepares that one file and opens the existing audio player; the user then taps **Play**. Opening an archive or a track never starts playback automatically.

## Ordering and supported tracks

A UTF-8 M3U/M3U8 playlist, when present, supplies track order and optional `EXTINF` titles. UTF-8 BOM, LF/CRLF, relative subdirectories and paths that go up to another directory within the archive are supported. Absolute paths, URL schemes, drive paths, control bytes and paths escaping the archive root are excluded. Playlist paths are treated as filenames, not percent-decoded URLs. If several playlists exist, the first in deterministic numeric filename order is used and the UI reports that choice.

Without a playlist, known audio filenames are sorted numerically (`Track2` before `Track10`) with deterministic byte/case tie breaks, independent of the device locale. Missing playlist members and unsupported audio types remain visible with an explanation. MP3, M4B/M4A, AAC, WAV, AIF/AIFF and CAF filename types may be opened; actual codec support is determined by the system audio player. Listed FLAC, Ogg, Opus and WMA tracks are marked unsupported. An invalid or oversized playlist produces an error instead of silently substituting another order.

## File ownership and resume

`RBABZArchive` owns an indexed `RBArchiveService` on the serial `RBABZWorker` queue. Only the selected audio member is extracted, in 64 KiB streaming chunks through the existing CRC/length-checked extraction API. Audio is never expanded into an `NSData` object or extracted as a whole archive.

There is one active ABZ cache lease. The selected file is limited to 128 MiB; failed, canceled and obsolete preparations remove their temporary directory. A live player or metadata load retains its lease. The reused `RBAudiobooks` controller invalidates obsolete UI work immediately, stops playback on departure, and releases the file only after all pending metadata loads have finished. It is valid to receive a short-lived “track still in use” message while a previously closed player finishes loading metadata; retrying after it closes avoids deleting a file still in use. Stale ABZ session folders are cleaned before the next extraction. The archive service also preserves its 64 MiB free-space reserve.

Resume and speed are stored under the stable archive identity plus member path. The stable identity excludes the boot-specific mount device number and does not include the temporary extraction path or inode. Separately, current source and extracted-file identities are checked during loading and before each Play. These stat fingerprints detect ordinary file replacement or modification; they are local identities, not authentication.

Playback reuses the established foreground player, seek slider, 15-second skips, speed control, embedded chapter navigation, interruption/route handling, and EPUB audio-session arbitration. Returning to the track list pauses the file. Automatic progression to the next archive track and background/lock-screen audiobook playback are not implemented.

## Bounds and cancellation

- Local browser: up to 500 M4B/MP3/ABZ files.
- Archive directory: the shared service limit of 20,000 entries.
- Track list: up to 2,000 playlist entries or candidate audio members.
- Playlist metadata: at most 256 KiB of valid UTF-8; paths at most 4,096 bytes and playlist titles at most 1,024 UTF-8 bytes.
- Selected audio/cache: one leased member, at most 128 MiB.

Leaving the archive or backgrounding it cancels a pending selection. Extraction itself is bounded and synchronous on its worker; an already-running extraction finishes before cleanup rather than being interrupted mid-write. Request generations prevent stale work from opening a player. The audio player remains paused until a fresh user Play action passes the identity checks.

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

The native checks compile for ARMv7, but have not run on the physical iPad in this cloud session. Remaining acceptance includes real audio formats, extended playback, back navigation during metadata loading/extraction, background cancellation, interruption and route changes, speed/resume across an app restart, and physical-device memory/disk behavior.
