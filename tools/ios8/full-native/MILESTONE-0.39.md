# Minstrel Text 0.39

This ARMv7 release targets the paired iPad mini on iOS 6.1.3. See the [reader guide](USER-GUIDE.md) for the controls.

## Read from the library

Open **Library → Storyteller**. A live session opens All Books. On a new session the reader can reuse the last server address and follows the normal sign-in flow. Tap the book title to read. A saved matching copy opens locally. Choose **Download** on the row or **More → Download for offline reading** inside an online book. You can leave the queue open or keep reading.

For known, authorized Storyteller read-along links the reader can prepare two visible books over Wi-Fi after scrolling settles. A preview is limited to the directory and a compact group of text and timing resources. It skips saved books, active transfers, arbitrary public links and large, scattered text sets. The reader indexes compact previews in the background. Opening a title takes over that work. Public HTTPS EPUB links start on selection.

The range client verifies exact byte boundaries and pins the strong ETag, size and optional server hash. The ZIP reader checks record framing and assembles small local packages for the existing CRC-checked extractor. The original book stays on the server. Chapter requests prime nearby text, illustrations and narration. Cache identity includes account, address and edition. The online reader uses its own cache generations and stores its place on the iPad. A new offline acquisition can pick up that place if its binding identifies the same edition and it has no local position. Uploading a position to Storyteller still requires the verified offline edition and a deliberate sync action.

## Transfer behavior

Two books can run at once. One eligible signed Storyteller download can use multiple byte ranges. The receiver writes in order and buffers at most two out-of-order 4 MiB pieces. Large transfers compare two and three concurrent requests on the actual connection. The queue reports download rate, remaining time, retries and final verification. The streaming digest is checked against the server, followed by one independent disk hash on a worker and a final edition check. A transfer interrupted by a normal app switch resumes when Minstrel returns. Signed jobs do not survive app termination.

## Measurements on the paired iPad

The live Wi-Fi fixture used a 25,373,991-byte synthetic EPUB with 145 sections on a temporary paired-only Windows HTTPS server. The first cold section rendered in 2.44 s. After catalog preparation, rendering took 0.14 s. These are native render measurements, excluding navigation animation. The full fixture matched SHA-256 with each connection count.

| Simultaneous requests | Final fixture run |
| --- | --- |
| 1 | 39.5 Mbps |
| 2 | 38.0 Mbps |
| 3 | 30.4 Mbps |

The test exercises the network and range receivers with a digest sink. Offline publication, authentication and UI behavior have separate checks. Throughput varies with the link, device load and server. The real Moby Dick ZIP has 434 entries. Its initial 290 text, metadata and timing entries require 914,515 compressed record bytes plus 65,557 directory bytes, a one-byte probe and any visible artwork. The subset and audio samples passed independent ZIP and MiniZip checks. The existing full offline copy was kept.

## Limits

Reading online requires a supported reflowable EPUB, HTTPS, exact range support and a strong ETag. ZIP64, encrypted publications, unsupported packages and some complex layouts cannot be read this way. Try a full download for supported local formats. The transfer limit is 2 GiB and individual narration files use the reader's existing 64 MiB limit. Temporary cache data may be reclaimed. iOS 6 does not provide unlimited background network time, so keep the app open for an uninterrupted download.

## Release checks on dev

Both IPAs passed the delivery checks. A second ordinary build matched byte for byte. The host suite passed normally and with address and undefined behavior sanitizers. The release Checks app passed reader, reliability, catalog-synthetic, p0, listening, playback, prepared, library, plain and text on iOS 6.1.3. The reader report included 114 successful OPDS and transfer assertions.

After a private backup, the ordinary reader was upgraded from 0.38 build 39. The iPad's full file digest and Storyteller SHA-256 receipt matched the 1,235,991,820-byte server copy. The ordinary reader opened the saved title page in 8.02 seconds on a cold cache, including 7.57 seconds indexing. The online timing above is a synthetic measurement. The already saved Moby Dick was not downloaded a second time.

To reproduce the optional network exercise, use `tests/online-fixture.py prepare` with the synthetic reference EPUB and an unused output path. The file hash must match the one expected by Checks. On dev the Windows benchmark helper serves only this file over the paired hotspot, on port 18445 for two minutes. Launch the explicit test with `tests/online-fixture.py run` and an unused report filename. This test never runs as part of the automatic mailbox commands.
