# Minstrel Text 0.39.1 · build 41

Minstrel Text 0.39.1 targets the first-generation iPad mini on iOS 6.1.3. See [the user guide](USER-GUIDE.md) and [transfer behavior](TRANSFERS-AND-STREAMS.md). The reader is native ARMv7 UIKit, Core Text and DTCoreText.

## Read while a book loads

1. Open **Library → Storyteller**. Use **Search Storyteller** to find a title. On Wi-Fi the catalog can prepare text and timing data for two visible signed read-alongs after scrolling stops. The reader also opens compatible public HTTPS EPUBs on selection.
2. Tap a supported title. Use the contents or search to jump to a passage. The reader fetches nearby content while you read or scroll. Missing artwork loads in small batches without holding up text. Search requests only text, limits each pass to 8 MiB of new records and reports gaps. A damaged chapter, structure package or narration cache can be repaired.
3. To keep the entire book, choose **Download** next to its title or **More → Download for offline reading**. Continue reading while it saves. Wait for **Saved on this iPad** before disconnecting. A matching verified file supplies subsequent chapter and audio requests. A changed file loses its association.
4. Open the saved file from the local **Library** for all offline tools, including explicit Storyteller position sync. A newly verified signed read-along keeps the online edition’s local reading and listening places, notes, bookmarks, finish mark and style choices. Existing local editions retain their own records. Older receipts require a background digest match before the catalog treats their file as a saved copy.

In paged mode the iPad can keep three small, text-only chapters in memory. It prepares the next one after you pause for a moment, using only text that has already arrived. Each return checks the chapter against the edition and current reading settings. The reader releases these pages on a memory warning, a book or style change, or a switch to the background. Illustrated chapters keep their separate artwork loading behavior.

Changing the server address, account or edition separates private cache and reading identities. Preparing nearby content never publishes your position. A saved filename cannot authorize a position update.

## Library and display checks

Reviewing the iPad screens exposed a missing Storyteller shortcut. The Library now waits until its actions are configured before loading the sort controls. It updates its toolbar when those actions change. A prepared book can load during a screen transition and waits for the screen to appear before opening. Cancelling the transition releases the prepared result.

An older receipt now shows **Checking…** during background verification. Reading remains available. The catalog, online recovery screen and open reader share the same check. If verification succeeds, **More → Open saved copy** opens the same edition with its existing local records. The test suite checks the toolbar action before and after the view loads, sorting, cancellation and pending copy controls.

The classic theme uses light icons on dark pages and darker icons on paper. Image captions and table headers follow reading preferences within the panel’s space. Long image descriptions scroll separately.

A rapid jump to the last page exposed missing text on the physical iPad. The old tiled view could drop one or both pieces of the final paragraph at the 8192-point boundary. The paged reader now uses an ordinary UIKit view the size of the visible text area. It draws directly from the current Core Text layout, below links and highlights. Switching to continuous reading releases this view. The runner checks both sides of the original boundary in real iPad screenshots.

## Use the available connection

When at least 48 MiB remain, the offline receiver compares one, two and three concurrent requests using 12 MiB of real download data at each width. It favors the fewest connections within 4% of the fastest sample. A sustained throughput drop can trigger up to two more comparisons. Writes remain in order. At most two 4 MiB pieces wait out of order. Up to two books can download at a time.

An interrupted range requests the missing suffix. A changed edition starts a checked replacement. A completed file can resume verification without a second full transfer in the same session. Final hashing runs on a worker. The reader checks the signed edition, full digest and independently reread file before publishing.

## Evidence and limits

The host integration check rebuilt and CRC-checked every entry in the current 1,235,991,820-byte Moby Dick file, including its 139 narration tracks. The 290 text, metadata and timing entries occupy 914,515 compressed record bytes in four runs. Adding the directory tail and one-byte probe gives 980,073 bytes before artwork, narration and protocol overhead. This is a byte count from the file. The 84,094,247-byte synthetic transfer also passed the host reassembly and checksum check with a forced disconnect.

## Physical iPad results

On the paired iPad mini running iOS 6.1.3, the Windows Storyteller gateway passed the system trust check. The approved, read-only Moby Dick test ran on build 41 at revision `145b00c`, before the paged drawing change. It requested 980,073 bytes for the title. The online reading engine and the live measurement routine were unchanged by the display correction. The cold native render took 4.01 seconds. Catalog preparation took 3.85 seconds in a separate run. Opening the prepared title then took 0.100 seconds. These timings exclude the approval step, UI animations and display drawing.

The first two chapters matched all 106 and 64 narration cues. Both audio tracks were cached in 4.92 seconds and the player prepared them silently. The adjacent chapter took 0.469 seconds to prepare. Once prepared, text retrieval on the worker took 0.50 ms forward and 0.68 ms back. Independent renders took 0.432 and 0.657 seconds. Forward and back navigation sent no new requests. The test read only two audio tracks and made no server position writes.

The synthetic Wi-Fi transfer was repeated after the display correction and measured actual device writes. Each row represents a full 84,094,247-byte test file. Rates are in megabits per second. The one-, two- and three-request samples are part of the transfer.

| Run | One | Two | Three | Selected | Overall | Retries |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Normal | 35.56 | 35.14 | 32.88 | 1 | 35.05 | 0 |
| Interrupted | 36.98 | 34.22 | 35.16 | 1 | 29.90 | 1 |

Both transfers selected one connection because the one-request sample was fastest. The receiver can use two or three on links where they make a larger difference. In the second run the test server closed one request after sending the first MiB of a 4 MiB range. The receiver kept that MiB. Both runs transferred exactly 84,508,874 bytes inclusive of reading setup, used up to three concurrent requests and passed the independent disk check. The test used the hotspot and an isolated Windows listener. It did not repeat the full personal book download.

The catalog validated the original title, author, cover, 145 sections and 137 timed sections. The original file’s SHA-256 verification runs separately from the cold catalog scan. See the `catalog` entry in `device-results.json` for both measurements. The isolated development build could not persist a Keychain session. Session-only access worked, so expect a new approval after quitting.

See [host checks](VERIFICATION.md), [iPad validation](REMOTE-VALIDATION.md) and the release’s `device-results.json` for the acceptance record. [Build 40](MILESTONE-0.39.md) has its own measurements.

## Compatibility

Online reading requires an unencrypted, supported reflowable ZIP32 EPUB, HTTPS, a strong ETag and exact byte ranges. Some books or servers need a complete download. iOS can reclaim temporary files. Keep the app open for uninterrupted transfers. A normal app switch checkpoints and resumes work on return. Signed-in jobs and URLs with query parameters last only for the current process. The app does not promise a fixed Wi-Fi rate or unlimited background execution.
