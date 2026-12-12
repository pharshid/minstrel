# Downloads and streamed audio on iPad

## What the library offers

Use **Library → Sources → Downloads & streams** to import an EPUB, MP3 or M4B from a direct HTTP or HTTPS address. Choose the file type explicitly. Downloads are limited to 2 GiB and keep 64 MiB free when iOS reports space. Minstrel checks EPUB packages and asks the local audio decoder to open audio before publishing. Only public audio has a **Stream** option. A packaged audiobook or signed-in acquisition needs a download first.

**Online catalogs** accepts Atom and JSON OPDS feeds. A catalog can expose navigation, facets, previous and next links, and localized titles. Selecting a link back to an earlier page returns to that page. Repeated links to the current page stop at the current page. Feeds have 256 KiB and 256 row limits. The navigation stack has a depth limit. The footer explains omitted purchases, loans and indirect or protected acquisitions.

A public feed with no query can be saved on the iPad. Up to 32 addresses are stored. Open the saved catalog and choose **Unsave** to remove its address. Supported search links substitute a single query value using `{searchTerms}`, `{searchTerms?}`, `{q}`, `{?searchTerms}` or `{?q}`. Parameter values are UTF-8 percent-encoded. Search stays on the same origin. External OpenSearch descriptors, arbitrary URI templates and automated purchase or loan flows are outside this subset.

## Transfer ownership and recovery

The application owns the queue. Leaving a screen does not cancel a file. One active file at a time shares the existing serialized OPDS worker, redirect and trust policy, format checks and collision-safe publication. The queue accepts up to 64 rows, including completed rows. Clearing a completed row leaves its file available in the library.

Both legacy builds use foreground transfers. Entering the background pauses active and waiting jobs. Return to the app and choose **Resume**. The app does not register background URL sessions or assume that a suspended process can finish a transfer.

Public query-free source URLs and titles are stored with random per-job filenames under the app’s private Library/MinstrelTransfers folder until publication or cancellation. Use public file paths without embedded secrets. Usernames and passwords in URLs are rejected. Query-bearing links and signed-in jobs live in memory for the session and lose their resumable state at process exit. Their private temporary files are eligible for cleanup on the next launch. No bearer credential belongs in a queue file. A signed-in job stays tied to its original account object. The Storyteller read-aloud path checks edition details before and after transfer and verifies the server’s full-file SHA-256 before binding a publication.

Restoration reads manifests before orphan cleanup. A recovered job is paused. A resumable prefix needs a matching SHA-256 digest, an exact source URL, a known total size and a strong ETag. The app checkpoints every 4 MiB and on an orderly pause. A resumed request uses Range and If-Range. The server must return the exact remaining tail with the same tag. A full HTTP 200 replaces the prefix. A mismatched 206 or 416 triggers one unconditional retry. When resuming is unsupported the next attempt starts over. After the last byte Minstrel recomputes SHA-256 from the private file and compares it with the running digest. This detects local corruption. For anonymous downloads it cannot authenticate the publisher.

## Audio ownership and resume

The remote adapter first probes a direct file without cookies or a saved credential. It requests a single byte and cancels after receiving headers. A redirect, unsupported MIME type or package is rejected. AVPlayer then opens the original address and controls buffering. The adapter requires a finite audio track and gives up after 30 seconds without progress while preparing, seeking or playing. A failed stream offers **Retry**. Playback requires **Play** after initial preparation or retry.

Seeking requires both a valid range probe and an available AVPlayer seekable range. The app retains playback time across launches only when a public resource has a strong ETag, a known size and a matching duration. The key hashes the URL, ETag and size and includes the duration. Stream positions are independent of EPUB reading anchors. AVPlayer retrieves the media itself, so the probe cannot pin all subsequent HTTP requests or govern its internal buffer size. No synchronized EPUB streaming or remote server-position publishing is performed for these files.

Local audio, extracted ABZ tracks and streams share the standalone session, sleep controls, interruption handling and Now Playing route. The reader pauses EPUB playback synchronously before standalone Play. Source changes retire outstanding callbacks. Restoring a saved time or completing a seek cannot independently start audio.

## Offline verification

Run `python3 -B tests/run-host.py` from this directory. The host runner includes `tests/transfer-core.c` for strong and weak validators, overflow, conflicting ranges, exact suffixes and one-byte stream probes. Its existing OPDS checks cover URL and parser limits, redirect policy, cancellation and atomic publication.

The native OPDS validation entry point includes private-file and synthetic HTTP fixtures. These exercise pause and resume through the actual transfer delegate, a changed ETag, cancellation, corrupted prefixes, excess bytes after a checkpoint, completed-file hashing, signed URL exclusion, search templates, audio edition matching, unsupported packages and signed Storyteller range metadata. These checks do not make a network request or play sound.

## Device and live-service acceptance

Record these separately from offline checks. Use disposable test files and an authorized test account.

1. Pause a large download. Leave the app, relaunch it and resume. Check exact final bytes, queue state and absence of duplicate publication. Repeat with the server changing its ETag, ignoring Range, returning 416 and dropping the connection. Exercise low storage and cancellation during validation.
2. Browse slow and partial OPDS feeds. Save and reopen a feed. Test a search with spaces, accents and an ampersand. Navigate a circular next link and confirm that a restricted purchase link cannot initiate a download.
3. With a range-capable public MP3 or M4B, confirm audible playback before full download, seeking, speed, sleep, lock-screen controls, interruption and source handoff. Repeat with ranges disabled and with a changed edition. Verify disconnect, Retry and explicit Play. Confirm that the manual reading anchor is unchanged.
4. Run the authenticated Storyteller 2.14.23 acquisition, independent anchor, second-client conflict, sign-out and Keychain restart sequence in [the integration contract](STORYTELLER-INTEGRATION.md). Record the signed build, target OS and server version. A synthetic response cannot establish live account or background behavior.
