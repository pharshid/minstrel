# Online reading, downloads and streamed audio on iPad

## Read a book now

Open **Library → Storyteller** to browse the last server you used. If prompted, enter its HTTPS address and sign in. For a public OPDS feed, choose **Library → Sources → Online catalogs → Open catalog** and enter its HTTPS address.

Tap an EPUB marked **Read now**. While you browse, Minstrel can prepare the details and text of up to two visible read-along titles at a time. This preview runs only on Wi-Fi while signed in to Storyteller. Eligible previews retain the first section so it can open quickly. Once you open a book, Minstrel renders the first readable section while preparing nearby chapters and narration as you move. Preparation follows your recent reading direction, with the current narration track kept first. Under memory pressure, speculative preparation is paused; the visible reading and active playback remain separate. Keep a connection available for new sections. A chapter can appear before its illustrations. Layout updates preserve your place.

Tap **Download** beside a title to save the complete book while you continue reading. Choose **Downloads** for progress. With a Storyteller read-along, open **More** and wait for **Saved on this iPad** before disconnecting. Minstrel switches to the verified matching file without replacing the open page. After a verified save, the reader reuses your place, study notes, finish mark and style choices for the same signed edition. Older downloads keep their previous local records. When you revisit a title from an earlier version, **Checking…** holds the offline action while Minstrel verifies the file. You can read online in the meantime. After verification, use **More → Open saved copy** for the same edition to return to your original local place. A failed check releases the download action. Temporary reading data can be cleared to free space. A server without suitable byte-range support or an unsupported ZIP layout may require a full download.

To share your place across devices, open a verified offline Storyteller read-along and choose **More → Storyteller sync**. Checking and sending positions are manual actions. Fetching nearby content does not send your position.

## What the library offers

Use **Library → Sources → Downloads & streams** to import an EPUB, MP3 or M4B from a direct HTTP or HTTPS address. Choose the file type explicitly. Downloads are limited to 2 GiB and keep 64 MiB free when iOS reports space. Minstrel checks EPUB packages and asks the local audio decoder to open audio before publishing. The separate **Stream** option is for public audio. Download packaged audiobooks and signed-in standalone audio before listening.

**Online catalogs** accepts Atom and JSON OPDS feeds. A catalog can expose navigation, facets, previous and next links, and localized titles. Selecting a link back to an earlier page returns to that page. Repeated links to the current page stop at the current page. Feeds have 256 KiB and 256 row limits. The navigation stack has a depth limit. The footer explains omitted purchases, loans and indirect or protected acquisitions.

A public feed with no query can be saved on the iPad. Up to 32 addresses are stored. Open the saved catalog and choose **Unsave** to remove its address. Supported search links substitute a single query value using `{searchTerms}`, `{searchTerms?}`, `{q}`, `{?searchTerms}`, `{?q}`, `{query}` or `{?query}`. A feed with one supported search link and other entries shows its search field at the top. Parameter values are UTF-8 percent-encoded. Search stays on the same origin. External OpenSearch descriptors, arbitrary URI templates and automated purchase or loan flows are outside this subset.

## Transfer ownership and recovery

Up to two downloads run at once. One eligible large signed-in Storyteller read-along can use up to three simultaneous byte ranges. When at least 48 MiB remain, the reader measures 12 MiB of the download at each connection count. It prefers the fewest connections within 4% of peak throughput and can measure again if the link slows down. No additional copy is downloaded to measure the connection. Minstrel retries temporary range failures automatically. The queue holds up to 64 entries, including completed jobs. Clearing a completed entry leaves its file in the library.

Leaving the queue lets you continue reading. Switching apps pauses transfers until you return to the same session. A job you paused yourself stays paused. Tap **Resume** for a manual pause or a public job recovered after relaunch. If a job fails, tap **Retry**. A fully received signed read-along can resume verification during the same session after a pause or connection failure. Minstrel reconfirms the edition with the server and checks the full file on disk. Keep Minstrel open through final verification.

Public query-free source URLs and titles are stored with random per-job filenames under the app’s private Library/MinstrelTransfers folder until publication or cancellation. Use public file paths without embedded secrets. Usernames and passwords in URLs are rejected. Query-bearing links and signed-in jobs live in memory for the session and lose their resumable state at process exit. Their private temporary files are eligible for cleanup on the next launch. No bearer credential belongs in a queue file. A signed-in job stays tied to its original account object. The Storyteller read-aloud path checks edition details before and after transfer and verifies the server’s full-file SHA-256 before binding a publication.

Restoration reads manifests before orphan cleanup. A recovered job is paused. A resumable prefix needs a matching SHA-256 digest, an exact source URL, a known total size and a strong ETag. The app checkpoints every 4 MiB and on an orderly pause. A resumed request uses Range and If-Range. The server must return the requested bytes with the same tag. A full HTTP 200 replaces the prefix. A mismatched 206 or 416 triggers one unconditional retry. When resuming is unsupported the next attempt starts over. After the last byte Minstrel recomputes SHA-256 from the private file and compares it with the running digest. This detects local corruption. For anonymous downloads it cannot authenticate the publisher.

## Audio ownership and resume

The remote adapter first probes a direct file without cookies or a saved credential. It requests a single byte and cancels after receiving headers. A redirect, unsupported MIME type or package is rejected. AVPlayer then opens the original address and controls buffering. The adapter requires a finite audio track and gives up after 30 seconds without progress while preparing, seeking or playing. A failed stream offers **Retry**. Playback requires **Play** after initial preparation or retry.

Seeking requires both a valid range probe and an available AVPlayer seekable range. The app retains playback time across launches only when a public resource has a strong ETag, a known size and a matching duration. The key hashes the URL, ETag and size and includes the duration. Stream positions are independent of EPUB reading anchors. AVPlayer retrieves the media itself, so the probe cannot pin all subsequent HTTP requests or govern its internal buffer size. These standalone streams have no synchronized EPUB text or Storyteller position updates.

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
