# Native OPDS catalogs

## Reader workflow

1. Choose **Library → Sources → Online catalogs**. From the welcome screen, start with **Open Library**.
2. Select **Open catalog**, paste the complete HTTP or HTTPS OPDS feed address, then tap **Open**. For a Storyteller account, choose **Connect Storyteller**, enter the HTTPS server origin, tap **Continue** and follow the browser approval instructions.
3. Browse the catalog. Tap a download row, check the format and server host, then choose **Download**. Manage the queue in **Library → Sources → Downloads & streams**. Leaving a catalog keeps the queue active. Going into the background pauses jobs. See [transfer recovery](TRANSFERS-AND-STREAMS.md).
4. Return to **Library** for EPUB files or choose **Library → Sources → Audiobooks** for M4B and MP3 files. Existing names receive a numeric suffix.

In an open anonymous catalog, the **+** button opens **Add source** with **OPDS catalog** and **Storyteller** choices. Use **Sign Out** to leave an authenticated Storyteller session.

## Supported catalog subset

The native implementation is independent of the earlier offline Python reference in tools/opds. It supports:

- OPDS 1.2 Atom feeds and standalone entries with namespace-aware titles and direct links. Relative links inherit XML base from feed, entry and link elements. Foreign namespaced link attributes are ignored.
- OPDS 2.0 top-level navigation and publications, standalone publication documents, one level of groups, and facet navigation. Plain and bounded localized title maps are displayed as text.
- Explicit next, previous, first, last, start and up links. Pagination runs only when a user follows a row.
- Direct EPUB, MP3 and MP4/M4B audio links using open-access/download relations or the generic acquisition fallback. Buy, borrow, subscribe, price-bearing and indirect-acquisition links are excluded. Generic acquisitions use the current catalog context: anonymous requests carry no bearer, while a signed-in Storyteller session supplies a bearer only within its selected HTTPS origin. A link never starts sign-in or a purchase flow.
- User-driven navigation to complete Atom or OPDS publication entries. Same-origin search supports a [limited set of URL templates](TRANSFERS-AND-STREAMS.md). HTML browsing, cover fetching and scripts are omitted.

The format and relationship mapping follows the official [OPDS 1.2 specification](https://specs.opds.io/opds-1.2.html), [OPDS 2.0 specification](https://specs.opds.io/opds-2.0.html), and [relationship registry](https://registry.opds.io/rel.html).

The [0.15 milestone](MILESTONE-0.15.md) introduced Storyteller device authorization. The [0.22 reader controls](MILESTONE-0.22.md) added manual position exchange for associated read-aloud editions under **More → Storyteller sync**. These controls have separate [live acceptance requirements](MILESTONE-0.23.md). Other authentication schemes, lending, purchases, DRM unlocking, OpenSearch, automatic synchronization and background transfers remain unsupported. Storyteller's audiobook-RPF ZIP acquisition is not a supported MP3/M4B or ABZ acquisition. Nested groups beyond the first level are marked partial. Catalogs that exceed the input limit should expose smaller, paginated feeds.

## Bounds and transfer behavior

| Input or operation | Bound |
| --- | --- |
| Decompressed feed data | 256 KiB |
| XML/JSON nesting | 32 levels |
| XML nodes | 10,000 |
| Displayed catalog rows | 256 |
| Links per publication or container | 32 |
| Strings accepted from catalog fields | 4,096 units/bytes at their respective parser boundary |
| Displayed titles | About 512 UTF-16 units, ending at a composed-character boundary |
| Open catalog navigation stack | 12 view controllers including Library |
| Redirects per request | 5 |
| Completed acquisition | 2 GiB, counted with uint64_t |
| Storage reserve | 64 MiB when free-space information is available |
| EPUB admission metadata | 64 KiB container and 256 KiB OPF |

Oversized or malformed optional collections are omitted and the feed reports partial coverage. XML DTD/entity declarations are rejected, and parsing does not load external resources. JSON nesting is checked before Foundation creates objects.

The reader issues GET requests without a cookie store, credential store or response cache. The classic iOS 6 build uses an NSURLConnection adapter. Anonymous requests have no Authorization header. An explicitly signed-in Storyteller session supplies its in-memory bearer only to the same HTTPS host and effective port; external redirects and cross-origin links in that context are refused. Sign-out invalidates the shared catalog-session object; a verified 401 also invalidates it. Every entered or catalog URL and each redirect target must be credential-free HTTP(S). HTTPS-to-HTTP redirects are rejected. Normal system certificate verification remains enabled; there is no trust override. Non-server-trust authentication challenges are cancelled. Failure messages do not print request URLs or response bodies.

Session delegates, parsing, file writes, validation, synchronization and publication share a serial work queue. Progress and completion callbacks run on the main queue. Stop records cancellation immediately under a short lock; it does not wait behind disk operations. The current system call may still finish before cleanup runs. Writes check cancellation between chunks of at most 64 KiB, and validation and synchronization check it before continuing.

Acquisitions stream directly into a private .opds-partials directory under App Documents. No whole-file NSData is constructed. Known lengths are checked before accepting a response; every data chunk also checks the remaining 2 GiB budget. Unencoded responses must match Content-Length at completion. Encoded responses are bounded by delivered bytes, since NSURLSession can decompress them. Free space is checked before writing and periodically during the transfer; write and fsync failures cancel it.

A completed temporary file is checked before publication. EPUB admission uses the existing bounded archive service to verify the ZIP directory and CRC-checked mimetype, container and package members. The same inspector used for local books checks the rootfile, EPUB version, package and spine layout, encryption declaration, manifest IDs and referenced XHTML and SMIL members. OPDS declines unsupported, corrupt and unverified packages, including multiple renditions. A local file with multiple renditions can open validated packages in the reading workspace. The workspace also handles supported fixed-layout downloads. Audio admission requires AVAudioPlayer to recognize a positive finite duration. These are admission checks, not complete EPUB conformance, rendering support or full audio-decoding tests.

Completed files become visible using same-filesystem link/unlink publication. Creating the destination hard link is atomic and fails if any file already uses that name, avoiding the overwrite race of a plain rename. After syncing the completed file, publication syncs the destination directory, removes the temporary name, and syncs its directory. A short commit gate then decides whether completion or cancellation won. Cancellation before that gate rolls back the newly created destination; cancellation after accepted completion keeps the saved file. Existing destinations are preserved. No lock spans file I/O, and stale callbacks cannot publish a second file.

Directory-sync errors fail the transfer rather than claiming success. Rollback removes only the newly linked inode and syncs its directory. Persistent filesystem errors can prevent confirmed rollback or cleanup; the UI reports that uncertainty instead of claiming a clean cancellation. Directory fsync support and hardware durability on the target iOS filesystem still require physical-device checks. Cancellation discards the job. At the next launch the transfer manager restores eligible records before cleaning orphan files. A temporary file that belongs to a paused resumable job remains outside the Library and Audiobooks inventory.

## Verification

The portable test exercises the actual shared C implementation for URL resolution and rejection, redirect policy, type and acquisition relations, 32-level parsing bounds, XML base resolution, the 2^31 byte boundary, successful publication across two directories, commit-gate cancellation rollback, missing-directory failure, and preserving an existing destination:

~~~sh
cc -std=c99 -D_POSIX_C_SOURCE=200809L -O2 -Wall -Wextra -Werror \
  $(pkg-config --cflags libxml-2.0) \
  tests/test-opds-core.c RBOPDSCore.c \
  $(pkg-config --libs libxml-2.0) -o /tmp/minstrel-opds-core-test
/tmp/minstrel-opds-core-test
~~~

RBOPDSNativeValidation supplies offline device assertions for actual Foundation/Atom row mapping, namespace exclusion, xml:base, pagination, OPDS 2.0 aliases/groups, malformed optional values, rejected addresses, EPUB metadata and input limits. Its synchronous transfer fixture takes an exclusive test window only when no real transfer owns a partial file; acquiring that window is bounded to five seconds and fails explicitly if unavailable. The fixture invokes real delegate methods with local response objects and tiny files. It checks orphan cleanup, cancellation, stale callbacks, incomplete lengths, oversized headers, exact 2 GiB acceptance followed by one-byte rejection, and HTTPS downgrade rejection. The boundary test adjusts the counter and writes one actual byte; it does not allocate or download 2 GiB.

An embedded versioned EPUB admission fixture exercises CRC reads, package admission, successful publication, numeric suffix collision handling, a single main-thread completion, late cancellation of an already saved file, and cancellation at the final commit gate. A separate bounded check verifies cancellation intent while the file queue is suspended. These direct delegate tests do not exercise NSURLSession scheduling or real server behavior. They start no network session and operate only in a private temporary directory.

The original ARMv7/iOS 8 implementation used offline fixtures. The [0.21 milestone](MILESTONE-0.21.md) subsequently recorded live Storyteller acquisition on one synthetic title. Repeat physical-device checks for redirects, large downloads, cancellation while decoding, disk-full handling, server TLS compatibility and form-sheet interactions on the candidate being tested.

## Storyteller read-aloud acquisition (0.18 candidate)

For the exact authenticated /api/v2/books/{uuid}/files?format=readaloud route, the transfer obtains bounded book details before downloading, verifies the full-file SHA-256 and stat/header agreement, and rechecks the same format details and local staged-file identity before publication. No redirect is permitted on a bound acquisition. A private token-free edition association candidate is saved after durable publication. Failure to save the association leaves the verified local EPUB available with an explicit warning. Other anonymous/ordinary acquisitions retain their existing behavior. A candidate is not proof of a current edition: rehash the local file and verify current server metadata before any future position operation. See [0.18 milestone](MILESTONE-0.18.md) for native fixture coverage and remaining live gates.
