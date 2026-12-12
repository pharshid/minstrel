# Minstrel Text 0.39.1 · build 41

This candidate targets the first-generation iPad mini on iOS 6.1.3. See [the user guide](USER-GUIDE.md) and [transfer behavior](TRANSFERS-AND-STREAMS.md). The reader is native ARMv7 UIKit, Core Text and DTCoreText.

## Read while a book loads

1. Open **Library → Storyteller**. Use **Search Storyteller** to find a title. On Wi-Fi the catalog can prepare text and timing data for two visible signed read-alongs after scrolling stops. The reader also opens compatible public HTTPS EPUBs on selection.
2. Tap a supported title. Use the contents or search to jump to a passage. The reader fetches nearby content while you read or scroll. Missing artwork loads in small batches without holding up text. Search requests only text, limits each pass to 8 MiB of new records and reports gaps. A damaged chapter, structure package or narration cache can be repaired.
3. To keep the entire book, choose **Download** next to its title or **More → Download for offline reading**. Continue reading while it saves. Wait for **Saved on this iPad** before disconnecting. A matching verified file supplies subsequent chapter and audio requests. A changed file loses its association.
4. Open the saved file from the local **Library** for all offline tools, including explicit Storyteller position sync. A newly verified signed read-along keeps the online edition’s local reading and listening places, notes, bookmarks, finish mark and style choices. Existing local editions retain their own records. Older receipts require a background digest match before the catalog treats their file as a saved copy.

In paged mode the iPad can keep three small, text-only chapters in memory. It prepares the next one after you pause for a moment, using only text that has already arrived. Each return checks the chapter against the edition and current reading settings. The reader releases these pages on a memory warning, a book or style change, or a switch to the background. Illustrated chapters keep their separate artwork loading behavior.

Changing the server address, account or edition separates private cache and reading identities. Preparing nearby content never publishes your position. A saved filename cannot authorize a position update.

## Use the available connection

When at least 48 MiB remain, the offline receiver compares one, two and three concurrent requests using 12 MiB of real download data at each width. It favors the fewest connections within 4% of the fastest sample. A sustained throughput drop can trigger up to two more comparisons. Writes remain in order. At most two 4 MiB pieces wait out of order. Up to two books can download at a time.

An interrupted range requests the missing suffix. A changed edition starts a checked replacement. A completed file can resume verification without a second full transfer in the same session. Final hashing runs on a worker. The reader checks the signed edition, full digest and independently reread file before publishing.

## Evidence and limits

The host integration check rebuilt and CRC-checked every entry in the current 1,235,991,820-byte Moby Dick file, including its 139 narration tracks. The 290 text, metadata and timing entries occupy 914,515 compressed record bytes in four runs. Adding the directory tail and one-byte probe gives 980,073 bytes before artwork, narration and protocol overhead. This is a byte count from the file. The 84,094,247-byte synthetic transfer also passed the host reassembly and checksum check with a forced disconnect.

See [host checks](VERIFICATION.md) and [iPad validation](REMOTE-VALIDATION.md) for reproduction. Release evidence belongs to the exact candidate being tested. The last paired-iPad timings in [0.39](MILESTONE-0.39.md) apply only to build 40.

Online reading requires an unencrypted, supported reflowable ZIP32 EPUB, HTTPS, a strong ETag and exact byte ranges. Some books or servers need a complete download. iOS can reclaim temporary files. Keep the app open for uninterrupted transfers. A normal app switch checkpoints and resumes work on return. Signed-in jobs and URLs with query parameters last only for the current process. The app does not promise a fixed Wi-Fi rate or unlimited background execution.
