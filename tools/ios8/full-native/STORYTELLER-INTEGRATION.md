# Storyteller integration assessment

Date: 2026-12-09

## Status and scope

This is a **source-reviewed integration design** for authentication and position interoperability. The [0.15 development candidate](MILESTONE-0.15.md) subsequently implemented the initial session-only device-authorization and scoped OPDS steps and passed offline native checks. The [0.16 candidate](MILESTONE-0.16.md) subsequently implemented and tested the bounded edition-proof and shared-sentence position model. Live authentication, secure storage, persistent download-to-edition binding and actual position synchronization are not established. It targets the official published **Storyteller web-v2.14.23** release, source commit **deb8bbf4fcdcbb17fe05a19807da4b70304455ad**.

A native integration is feasible for explicitly publishing and retrieving a shared read-aloud sentence. Storyteller 2.14.23 cannot losslessly synchronize Minstrel's independent reading and listening anchors through its existing positions API. The server stores one timestamped Readium locator per user and book. Minstrel must retain its richer local state and treat the remote position as a separately selected shared location.

The positions route, database position model, authentication implementation, audiobook locator helper, and book routes were retrieved directly at web-v2.14.23. The official comparison from web-v2.14.23 to the initially inspected web-v2.14.25 changes nine version/toolchain/settings-form files; the reviewed API and locator implementation is unchanged. Current beta/main progress APIs are outside this contract. Do not select an API merely because a newer source tag exists.

Sources: [pinned source revision][source-revision], [official tag comparison][source-compare], [official API documentation guidance][api-docs].

### Deployment status, separate from API compatibility

See [the current Windows deployment](STORYTELLER-DEV.md) for dev operations and [Minstrel Text 0.39.1](MILESTONE-0.39.1.md) for iPad HTTPS, catalog, reading and transfer evidence. The source assessment below records the original integration contract and historical milestones.

No Storyteller account, user identity, or book binding was assumed during this review. Initial admin onboarding at /init requires email, full name, username, and password. That identity selection remains a separate setup action. The original assessment preceded the 0.15 implementation; the installed 0.14 reader remains anonymous-only.

Source: [stable onboarding page][init-page].

## 1. Stable API endpoints and authentication

Paths below are relative to the configured Storyteller server origin. The integration must retain and validate the chosen origin, account, and book binding across asynchronous operations.

| Operation | Method and path | Authentication / permission | Request and response |
| --- | --- | --- | --- |
| Start device authorization | POST /api/v2/device/start | No authenticated session required | No required body. Returns the device-authorization object shown below. |
| Exchange approved device code | POST /api/v2/device/token | Device-authorization flow | JSON or form data containing device_code. Returns an opaque bearer session token after user approval. |
| Password token alternative | POST /api/v2/token | Existing username/email and password | Form fields usernameOrEmail and password. Returns token object; invalid credentials produce 401. This is not the preferred initial native flow. |
| Identify signed-in account | GET /api/v2/user | Bearer token or server session | Returns id, username, name, email, and permissions. |
| List books | GET /api/v2/books | bookList | Returns book records with server UUIDs, format metadata, and user-specific position data. |
| Get one book | GET /api/v2/books/{bookUuid} | bookRead | Returns the selected book and related format metadata. |
| Download read-aloud edition | GET /api/v2/books/{bookUuid}/files?format=readaloud | bookRead; Bearer supported; Basic explicitly allowed when OPDS is enabled | Returns EPUB bytes and identity/change-detection headers. Supports a single HTTP byte range. |
| Retrieve shared position | GET /api/v2/books/{bookUuid}/positions | bookRead; Bearer/session | Returns position, or 404 when no position exists. |
| Publish shared position | POST /api/v2/books/{bookUuid}/positions | bookRead; Bearer/session | JSON containing locator and timestamp. Success 204; timestamp conflict 409. |

Sources: [device start][device-start], [device token][device-token], [password token][password-token], [current user][current-user], [book listing][book-list], [book detail][book-detail], [file download][book-files], [positions route][position-route].

### Device-authorization schema

The start response is:

~~~ts
type DeviceAuthorization = {
  device_code: string
  user_code: string
  verification_uri: string
  verification_uri_complete: string
  expires_in: number
  interval: number
  qr_svg_url: string
}
~~~

The stable implementation sets the device authorization expiry to 900 seconds and its polling interval to 5 seconds. Use the actual returned values rather than hard-coding them. Show the verification URL and user code so the user can approve access through their own browser/account.

The token request can be:

~~~json
{"device_code":"<code returned by device/start>"}
~~~

with Content-Type application/json. Form data containing the same field is also accepted.

The success response is:

~~~ts
type DeviceTokenResponse = {
  access_token: string
  token_type: "bearer"
  expires_in: number
  interval: number
}
~~~

The device-token route returns structured errors with an error string and optional error_description. Relevant cases include invalid_request, invalid_grant, authorization_pending, slow_down, access_denied, expired_token, and server_error. Pending approval and slow-down are HTTP 400 responses in this implementation. Respect the polling interval; do not treat every non-2xx response as an immediate permanent login failure.

Store the token in Keychain, bind it to the explicit server/account, and obtain the account id from GET /api/v2/user. The token is an opaque server session token, not a locally verifiable JWT. Handle 401 by reauthentication. Do not infer a standard OAuth refresh protocol or seconds-based token lifetime solely from the name expires_in; validate expiry handling against the pinned server before scheduling client expiry. The device authorization's documented interval/expiry constants are distinct from the session-token issuer's expiry calculation.

Sources: [device authorization model][device-model], [token issuer and auth wrapper][auth], [official mobile device login][mobile-device], [official mobile secure session storage][mobile-session].

### Bearer versus Basic authentication

The native REST client should send:

~~~http
Authorization: Bearer <opaque session token>
~~~

The official mobile API client does this and omits cookies. The positions route uses the permission wrapper without enabling Basic authentication. A Basic-authenticated OPDS feed does not establish that the same credentials can be sent directly to the positions endpoint.

Selected download/OPDS routes explicitly enable Basic when OPDS is enabled. The official documentation lists /opds/v1 and /opds/v2 as catalog endpoints and describes Basic as their default authentication mechanism. Catalog acquisition and progress synchronization remain separate workflows.

Sources: [auth wrapper][auth], [official mobile REST client][mobile-api], [official OPDS documentation][opds-docs].

## 2. Position body and response schemas

The stable source defines:

~~~ts
type Position = {
  locator: ReadiumLocator
  timestamp: number
}

type ReadiumLocator = {
  href: string
  type: string
  title?: string
  locations?: {
    fragments?: string[]
    progression?: number
    position?: number
    totalProgression?: number
    cssSelector?: string
    partialCfi?: string
    domRange?: {
      start: {
        cssSelector: string
        textNodeIndex: number
        charOffset?: number
      }
      end?: {
        cssSelector: string
        textNodeIndex: number
        charOffset?: number
      }
    }
  }
  text?: {
    before?: string
    highlight?: string
    after?: string
  }
}
~~~

The GET response adds userId and bookUuid:

~~~ts
type PositionResponse = {
  userId: string
  bookUuid: string
  locator: ReadiumLocator
  timestamp: number
}
~~~

The official clients use Date.now(): timestamps are Unix-epoch **milliseconds**, not seconds and not Apple's reference-date interval. Record a proposal's timestamp when the underlying user action occurs. Retrying an offline proposal must not silently turn it into a new reading action.

The route casts the request to Position and forwards its fields. A 204 response proves storage acceptance, not that another client can resolve the locator. Minstrel must validate data types, finite numeric values, resource identity, supported locator form, and publication resolution itself.

Sources: [position type and persistence][position-model], [position route][position-route], [official client position events][mobile-sync].

### Example for a verified read-aloud fragment

~~~json
{
  "locator": {
    "href": "EPUB/Text/chapter01.xhtml",
    "type": "application/xhtml+xml",
    "locations": {
      "fragments": ["ch1-s17"]
    }
  },
  "timestamp": 1796817600123
}
~~~

These are illustrative values. Use the actual publication member URI, verified fragment ID, and event timestamp. The stable data model permits omitted progression fields. This minimal fragment form does not establish accurate remote percentages or automatic completion behavior.

Readium's locator model requires href and type and keeps fragments separate from href. Progression values are fractions in [0,1]; position is a publication index, not a rendered character offset. Its format guidance recommends additional progression information when it can be correctly derived.

Sources: [Readium locator model][readium-locators], [Readium format guidance][readium-formats].

## 3. Conflict and status behavior

The database keeps one row keyed by user and book. It does not expose separate reading and listening positions.

| Incoming update relative to stored position | Stable server behavior |
| --- | --- |
| No stored position | Insert it. |
| Earlier timestamp | Reject with 409. |
| Equal timestamp, different locator | Reject with 409. |
| Equal timestamp, equivalent locator | Accept without replacing it. |
| Later timestamp | Replace the stored locator. |

POST returns an empty 204 on success. A conflicting response includes a message that the existing position has a later timestamp; the implementation also treats equal-timestamp/different-locator updates as conflicts.

This is timestamp ordering, not a server revision or compare-and-swap protocol. Client clock errors can affect ordering. On 409:

1. GET the current remote position.
2. Keep the pending local proposal and both local anchors.
3. Validate the remote locator against the bound edition.
4. Present the relevant choice to the user.
5. Issue a new publication action only for a new explicit decision; never repeatedly refresh the old timestamp to force it to win.

The official mobile synchronization listener fetches the server position after a 409.

The position write also affects reading status. A position with totalProgression below 0.98 can change "To read" to "Reading"; a value at or above 0.98 can change "To read" or "Reading" to "Read". Missing totalProgression is treated as zero for this logic. Do not fabricate completion percentages.

Sources: [database conflict and status logic][position-model], [official mobile synchronization listener][mobile-position-sync].

## 4. Locator precision and Minstrel mapping

| Minstrel state | Compatible stable Storyteller representation | Limit |
| --- | --- | --- |
| Verified read-aloud narration cue | XHTML href, application/xhtml+xml, exact SMIL text fragment in locations.fragments[0] | Sentence/fragment precision. |
| Listening offset inside a cue | Not emitted as a separate field by the official read-aloud locator generation | Preserve the local offset; a remote read-aloud resume resolves to the clip start. |
| Reading position within a verified narrated fragment | The same XHTML fragment locator | Explicitly disclose sentence-level rounding. |
| Arbitrary rendered UTF-16 reading offset | No direct equivalent | Requires mapping to original XHTML DOM/CFI; cannot reuse the raw offset as a Readium position or DOM charOffset. |
| Independent reading and listening anchors | No two-slot representation | Publish one selected anchor and keep both locally. |
| Standalone audiobook position | Actual audio resource href/MIME and a t=<seconds> fragment, with duration-derived progression | Requires the exact server audiobook manifest/resource mapping. |

### Read-aloud locators

The official iOS client creates a locator from the XHTML resource and the SMIL text fragment ID. Its synchronization listener resolves that locator to a clip and seeks to clip.start. The server's read-aloud position does not preserve Minstrel's intra-cue offset.

For an initial native implementation, accept only a supported XHTML member and verified existing fragment in the bound publication. Normalize resource paths consistently, including percent encoding and archive-root resolution, and reject paths outside the verified publication. An XHTML fragment ID and an audio time fragment are media-specific forms and must not be interpreted interchangeably.

Sources: [iOS BookService locator generation][ios-book-service], [iOS narration clip events][ios-player], [official synchronization listener][mobile-sync], [Readium locator semantics][readium-locators].

### Rendered text offsets are not DOM locations

Minstrel stores rendered/selectable UTF-16 anchors and locally verified text ranges. Readium's domRange specifies a CSS-selected original document element, a child text-node index, and a character offset within that node. Partial CFI also describes the original document structure.

A rendered chapter offset does not prove that mapping. Minstrel must not serialize its textAnchor into domRange.charOffset, partialCfi, position, or a guessed percentage and call it exact synchronization. Locators containing only unsupported DOM/CFI/progression forms should produce an honest unsupported-location result in the first phase.

Source: [Readium HTML locator extension][readium-html]. Local model: RBReadingPositionCoordinator.m.

### Standalone audiobook locators

The official helper emits:

~~~ts
{
  href: track.relativeUri,
  title: track.title,
  type: track.mimeType,
  locations: {
    fragments: ["t=<seconds within this track>"],
    progression: position / track.duration,
    totalProgression: (durationBeforeTrack + position) / totalDuration
  }
}
~~~

This needs the server's ordered resource manifest and trustworthy durations. A local MP3/M4B filename or ABZ member name alone does not establish equivalence to the server's audiobook resource. A local read-aloud audio resource is also not automatically the same asset as a standalone audiobook format.

The official client has fallbacks involving total progression when switching formats. Those fallbacks are not evidence of exact cross-format location equivalence and should not be used as proof that two Minstrel anchors can be merged losslessly.

Sources: [official audiobook locator helper][mobile-audiobook], [official locator/clip resolution][mobile-readium].

## 5. Portable publication identity and edition changes

A native binding should contain at least:

~~~text
server origin
authenticated user ID
server book UUID
selected format = readaloud
server format UUID
verified downloaded EPUB SHA-256
local file identity for change detection
last observed server format fingerprint and ETag
last accepted remote position and timestamp
~~~

The server book UUID identifies its library record. Ebook, audiobook, and read-aloud formats have separate UUIDs and metadata. The UUID does not by itself prove that local bytes match the current read-aloud edition.

The following fields have different roles:

| Value | Meaning | Suitable use |
| --- | --- | --- |
| Server book UUID | API record identity | Address the intended server record. |
| Server format UUID | Format record identity | Distinguish the selected read-aloud from sibling formats. |
| readaloud.fingerprint | Stat-based f:<size>:<mtimeSec> | Detect ordinary server file changes; not a content hash. |
| ETag | Derived from file mtime and size in this endpoint | HTTP change/range validation; not a content digest. |
| X-Storyteller-Hash | Full-file SHA-256, streamed from file bytes | Verify the downloaded edition or an identical existing local copy. |
| Minstrel local reading key / file identity | Local stat-based identity and renderer context | Detect local replacement and address local state. |
| Title, filename, ISBN, EPUB identifier | Descriptive/publication metadata | Candidate matching only; insufficient proof of identical locations. |

Retain the server/account/book/format association at download time, verify the full local bytes against X-Storyteller-Hash, and invalidate/reverify when either side's identity or edition indicators change. Stream hashing rather than creating a whole-file NSData for large read-aloud EPUBs. Do not silently rebind after realignment or replacement: chapter content and fragment IDs may have changed.

Sources: [book and format relationships][books-model], [database schema][database-schema], [stat-based fingerprint][fingerprint], [streamed SHA-256][file-hash], [download headers][book-files].

## 6. Verified implementation phases

### Phase 1: bounded locator and binding model

Implement a model layer that can create and resolve only the supported read-aloud fragment locator. Keep the remote binding and remote timestamp separate from Minstrel's existing reading/listening snapshots.

Validate URI encoding, member containment, fragment existence/uniqueness, MIME type, malformed JSON, finite numbers, timestamp units, edition changes, and preservation of the unselected local anchor. Use generated fixtures containing Unicode, encoded paths, repeated text, stale IDs, and missing fragments. Character-offset or percentage fallbacks must fail explicitly until implemented and verified.

### Phase 2: authenticated, manual server connection

Add user-entered server configuration, device authorization, Keychain storage, current-user lookup, bounded book discovery, and explicit read-aloud binding. Do not assume credentials, create an account with invented personal fields, or infer a book association from a filename.

Use the actual pinned endpoints and response schemas above. Bound response bodies and book lists, prevent credential forwarding across unrelated origins, and cancel stale work when the server/account/book changes. Keep 401, 403, 404, 409, network errors, and unsupported server versions distinguishable.

A loopback-only server is not directly reachable from the iPad. A separately authorized reachable endpoint or tunnel must exist before device acceptance; local process health does not prove client connectivity.

### Phase 3: manual shared-sentence actions

Expose:

- Pull shared sentence.
- Publish reading sentence.
- Publish listening sentence.

For reading publication, use a demonstrably associated narration fragment and disclose sentence-level precision. For listening publication, use the saved cue fragment while retaining the exact local intra-cue offset.

Preview and validate an incoming remote location before applying it to the user-selected reading or listening anchor. Preserve the opposite anchor. Do not start playback solely because remote state arrived. Keep retry timestamps tied to the original action and use the explicit 409 resolution flow.

Do not claim automatic, exact, or lossless progress sync at this phase.

### Phase 4: prove live interoperability before release

Against a running pinned server and a generated read-aloud fixture:

1. Authenticate a deliberately selected test account and bind the exact edition.
2. Publish from Minstrel and verify that the official client resolves the same fragment.
3. Publish from the official client and verify Minstrel's chapter/fragment resolution.
4. Exercise older and equal-timestamp conflicts, offline retry, account changes, and edition replacement.
5. Confirm that read/listen divergence and exact local intra-cue offsets survive unrelated remote actions.
6. Verify real iOS 8 network, Keychain, lifecycle, and UI behavior on the target device.

Source review, portable model checks, and ARMv7 compilation do not substitute for this acceptance.

### Later phases

Arbitrary reading positions require canonical original-document DOM/CFI mapping. Standalone audiobooks require verified manifest/resource/time mapping. Automatic synchronization needs a deliberate conflict and intent policy. Annotation interchange is another separate model; Minstrel's local quote-export JSON is not a Storyteller progress or annotation API payload.

## 7. Review evidence

The read-only research copies on dev are:

- /home/pharshid/workspace/storyteller-api-review-20261209 — sparse official source checkout.
- /home/pharshid/workspace/storyteller-api-review-raw-20261209 — inspected files and compare-2.14.23-to-2.14.25.json.
- /home/pharshid/workspace/storyteller-api-review-2.14.23-20261209 — directly fetched stable files and sources.json with revision/hash evidence.

Directly fetched web-v2.14.23 source hashes include:

| File | SHA-256 |
| --- | --- |
| applications/web/src/app/api/v2/books/[bookId]/positions/route.ts | e3c36f8d8f50a1c9aa9f571c43971651476d1dbc3a615999e95d19bf6da17a27 |
| applications/web/src/database/positions.ts | fa9f5a2bcba8b00369b5def8cbd975a1691ec22645a0efc5d89cd62056e233f8 |
| applications/web/src/auth/auth.ts | 2cde581cf10c17abe6bce1bed056ff1c0a2573a2d92e15ecf39ff55b2d22fbbb |
| applications/mobile/modules/readium/audiobook.ts | f8d978fb18e725388b9c9870914f58c33776cfbe49c6c14012a017239b6e294e |

These establish the reviewed source snapshot. They are not build or device-execution evidence.

## Primary sources

All implementation links below are pinned to web-v2.14.23. General documentation and Readium specifications are linked separately.

[source-revision]: https://gitlab.com/storyteller-platform/storyteller/-/commit/deb8bbf4fcdcbb17fe05a19807da4b70304455ad
[source-compare]: https://gitlab.com/storyteller-platform/storyteller/-/compare/web-v2.14.23...web-v2.14.25
[api-docs]: https://storyteller-platform.dev/docs/migrations/from-v1-to-v2/
[opds-docs]: https://storyteller-platform.dev/docs/reading/opds/
[init-page]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/app/%28v2%29/init/page.tsx
[device-start]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/app/api/v2/device/start/route.ts
[device-token]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/app/api/v2/device/token/route.ts
[device-model]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/database/deviceAuthorizations.ts
[password-token]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/app/api/v2/token/route.ts
[current-user]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/app/api/v2/user/route.ts
[book-list]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/app/api/v2/books/route.ts
[book-detail]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/app/api/v2/books/%5BbookId%5D/route.ts
[book-files]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/app/api/v2/books/%5BbookId%5D/files/route.ts
[position-route]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/app/api/v2/books/%5BbookId%5D/positions/route.ts
[position-model]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/database/positions.ts
[auth]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/auth/auth.ts
[mobile-api]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/mobile/store/serverApi.ts
[mobile-device]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/mobile/auth/deviceCodeLogin.ts
[mobile-session]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/mobile/auth/saveServerSession.ts
[mobile-sync]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/mobile/store/listeners/syncListeners.ts
[mobile-position-sync]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/mobile/store/listeners/positionSyncListener.ts
[ios-book-service]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/mobile/modules/readium/ios/BookService.swift
[ios-player]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/mobile/modules/readium/ios/AudiobookPlayerActor.swift
[mobile-audiobook]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/mobile/modules/readium/audiobook.ts
[mobile-readium]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/mobile/modules/readium/index.ts
[books-model]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/database/books.ts
[database-schema]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/database/schema.ts
[fingerprint]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/assets/library/fingerprint.ts
[file-hash]: https://gitlab.com/storyteller-platform/storyteller/-/blob/web-v2.14.23/applications/web/src/assets/fs.ts
[readium-locators]: https://readium.org/architecture/models/locators/
[readium-html]: https://readium.org/architecture/models/locators/extensions/html.html
[readium-formats]: https://readium.org/architecture/models/locators/best-practices/format.html

## 0.18 implementation receipt

The [0.18 candidate](MILESTONE-0.18.md) wires the edition model into exact authenticated read-aloud downloads and persists a bounded token-free association candidate. Local delegate tests prove pre/post metadata checks, full-file hashing, publication/cancellation and binding readback. The server now contains an ALIGNED synthetic read-aloud imported using its supported watch rule. No live authenticated download or position API call has passed yet. Revalidation of the stored association and the explicit pull/publish actions remain required.

## 0.19 implementation receipt

The [0.19 candidate](MILESTONE-0.19.md) adds an explicit one-shot position transport. It rehashes the locally acquired file, checks current authenticated book details, verifies the full server file hash via an exact one-byte range with the saved If-Range ETag, and repeats book detail/local identity checks before position requests. It preserves the original publication timestamp, retrieves the current remote position on HTTP 409, and reports uncertain POST outcomes without automatically resending. The server does not provide an atomic compare-and-set across edition metadata and position writes. Reader preview/commit and action UI remain unwired. Actual iPad Wi-Fi TLS 1.2 health with scoped development CA verification passed; normal system trust approval and live authorized actions are pending.

## 0.21 live acceptance

The [0.21 device report](MILESTONE-0.21.md) supersedes the earlier pending live gates. After user-approved system trust and device-code authorization, the actual native client acquired the designated read-aloud over HTTPS, verified its exact edition and bytes, resolved its real SMIL fragment, and completed one position POST/GET and deliberate stale-proposal 409 with exact readback. The server independently retained the accepted timestamp and locator. In-memory previews preserved the other local anchor. This proves the exercised live transport and model path for the synthetic publication, not production reader UI/commit wiring or general automatic synchronization.

## 0.22 production reader controls

The [0.22 milestone](MILESTONE-0.22.md) adds manual reader-facing pull/publish, exact sentence preview and store-first independent anchor application. The physical iPad passed 77/77 top-level assertions, including all 20 new reader UI checks, and all existing nested suites. The synthetic remote envelopes exercise the real native reader and SQLite commits, not live API requests through these controls. The 0.21 transport acceptance is separate. Real-account use through production controls, actual secure session persistence and extended/manual acceptance remain pending. The ordinary 0.14 database was byte-identical.

## 0.40 synchronization audit and pending-write recovery policy — 14 December 2026

The installed 2.14.23 integration retains a single shared read-aloud sentence
per account/book. The existing explicit position controller freezes the local
snapshot and render options, verifies the acquired edition through local SHA-256,
detail/range/detail, and separately previews/apply reading or listening.
RBStorytellerSync preserves the proposed timestamp within one operation and
classifies uncertain writes. The controller persists a pull-required marker
before publication, but does not persist the complete proposal across process
death. The existing preference set is bounded to 128 bindings and is not a
durable pending-write journal. WebDAV has independent pending/outgoing/base
files, conditional writes, stable study record IDs and explicit tombstones.

### Policy for the next implementation increment

- Default to disabled. A per-origin/account/book/edition opt-in chooses at most
  one local anchor (reading or listening) to publish as Storyteller's shared
  sentence. Never equate the server sentence with both local anchors. A pulled
  sentence is a preview; applying it requires an explicit anchor choice and
  must not start audio, change the other anchor, or enqueue an echo.
- Eligible local intent is a genuine user navigation/playback advance committed
  to the existing store, not initial restore, reflow, cache warming, search
  preview, remote application, or UI state restoration. Coalesce only eligible
  newer local intents before a write; never change a staged operation's timestamp.
  Bind an immutable proposal, UUID, original timestamp, reviewed remote baseline
  (verified absence or exact locator/timestamp), source anchor and edition to a
  separate durable journal. Do not retain tokens or passwords in it. Stage and
  verify the journal before any POST. Fail closed if staging fails, the account
  changes, opt-in is revoked, edition differs or the captured intent is stale.
- On reconnect or process restart, first revalidate the exact scope and edition,
  then read the current position. Match the entire validated locator and the
  original timestamp. A matching remote is an acknowledgement, not an instruction
  to move either local anchor. Distinguish authenticated 404 from an unknown
  response. Only an unchanged previously reviewed remote baseline and current
  authorization can make the original proposal eligible for replay. Creation,
  deletion, changed locator or timestamp, conflict, unavailable baseline and
  edition change require review. Do not refresh an old timestamp to force it to
  win. No automatic write is currently enabled.
- Storyteller timestamp ordering is not compare-and-swap. A new remote edit can
  race between GET and POST; the server rejects an older or equal conflicting
  timestamp but does not reject every unseen concurrent edit. The recovery
  classifier alone cannot guarantee lossless multi-client convergence.
- Notes, highlights, vocabulary, bookmarks and supported appearance remain
  separate from Storyteller positions. Use the existing explicitly configured
  private HTTPS WebDAV snapshot contract, not invented Storyteller endpoints.
  Preserve separate local reading/listening fields, per-record stable IDs,
  explicit deletion markers, conditional ETags and reviewed conflict decisions.
  Missing rows do not imply deletion. Any automatic upload needs its own opt-in,
  durable revision journal, capability check and interruption/convergence tests.
  Do not auto-apply an incoming appearance or delete a local record merely because
  it is absent remotely.
- Before wiring a scheduler, exercise synthetic isolated accounts and editions:
  crashes before stage/after stage/before send/after accepted POST/before local
  acknowledgement; lost responses; two-client edits with earlier/equal/later
  timestamps; changed/deleted remote; account and edition replacement; opt-out;
  independent reading/listening anchors; conditional WebDAV conflicts and
  tombstones. Personal account writes are excluded.

The first offline foundation is RBSTReconcilePendingPosition in
RBStorytellerCore.c. Its decision tests exercise 20 recovery cases, including
an exact prior acknowledgement, unchanged reviewed baseline, competing edits,
creation/deletion, unknown GET, opt-out and invalid binding/timestamps. It
does not persist a journal, make requests, apply anchors or enable automatic
sync. Production integration, device validation of the new policy and
two-client service tests remain pending.

Host verification: focused Storyteller C suite and the complete Linux host runner passed with -O2 -Wall -Wextra -Werror. No production transport caller or device build was changed for this recovery-policy increment.

### Durable pending-position storage

RBStorytellerJournal.c adds an isolated SQLite schema (version 1) with
rollback journaling and FULL synchronous commits. The caller must open a
dedicated private database, initialize each connection and serialize access.
It does not migrate or reuse the ordinary reading database.

One immutable pending operation per origin/account/book scope retains the
edition and local-intent digests, operation UUID, anchor choice, original
millisecond timestamp, canonical XHTML href, verified sentence fragment and
reviewed remote baseline (authenticated absence or whole-locator digest and
timestamp). No arbitrary request body, credentials or authorization URL is
part of the record schema. The caller must supply canonical digests from
verified data; their construction and production store wiring remain pending.
An attempted write is marked durably before any send. Only this marker can
change while an operation is pending. Re-staging the same operation is
idempotent; competing proposals, stale operation IDs/editions and invalid
records fail closed. Capacity is 128 pending scopes with no eviction.
Completion requires the matching current record and either a verified
acknowledgement of a dispatched operation or explicit abandonment.
These are caller assertions, not a substitute for trusted HTTPS revalidation,
fresh user intent or the recovery classifier.

Linux host tests exercise process exits after committed stage and dispatch,
uncommitted dispatch/deletion rollback, database-full failure, capacity,
competing connections and malformed stored values. All 25 C suites and 236
Python cases passed. The isolated journal-seed / journal-restore pair on
iPad2,6 / iOS 6.1.3 reopened the fixture with SQLite 3.7.13 across distinct
processes and mailbox sessions, verified the immutable records and dispatch
marker, refused conflicting editions and premature acknowledgement, cleared
only the intended fixture operation, and removed the disposable database.
The native reader suite and Keychain availability passed. See
tests/evidence/0.40-sync-journal.json.

Only the isolated Checks package was installed. No real account data,
production reading database, server positions, or production journal were
modified. The ordinary reader remains on the cache-r3 candidate. Next steps:
canonical scope/edition/intent and complete-locator digest adapter, a private
production store wrapper and explicit opt-in controls, transport preflight
and acknowledgement integration, then isolated two-client interruption tests.
Automatic synchronization remains disabled.
