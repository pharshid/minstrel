# Milestone 0.14 — native reader, catalog and format candidate

**Historical pre-installation host/build receipt.** The same binary was subsequently installed and passed the [automated physical-device gates](MILESTONE-0.14-DEVICE.md); manual and extended acceptance remain pending. Recorded 9 December 2026 (Asia/Tehran). The latest device-validated baseline remains [0.13](MILESTONE-0.13-DEVICE.md). This session did not install the new IPA or execute its native assertions on the iPad.

Source: `f49a33cd06be216b2ce7fefdbcb98261d976e0f9` on `ios8-modernization`. The source tree was clean when the combined build started. Subsequent report/documentation commits do not change the recorded binary. [Machine-readable evidence](tests/evidence/0.14-candidate-results.json) · [Current roadmap](ROADMAP.md) · [Verification procedure](VERIFICATION.md).

## Delivered scope

| Area | Current behavior |
|---|---|
| Search | Rendered chapter/book search with case/diacritic matching, repeated-occurrence navigation, exact range/fingerprint verification, cancellation and partial-result feedback. Whole-book scans cover up to 256 sections, 8 MiB of XHTML and 100 results. |
| Bookmarks | Exact saved anchors survive verified same- and cross-chapter navigation. A bookmark jump stops automatic following only when its target is verified; unsuccessful navigation preserves prior state. |
| Highlights and notes | Schema-5 persistent highlights, editable notes, selectable-text actions, bounded yellow overlays on the main Core Text page, system dictionary lookup and explicit JSON export. Exact chapter/quote/range checks prevent applying a note to changed text. |
| Navigation races | New manual reading/listening intent invalidates a delayed annotation jump, preventing stale worker completion from overriding a newer user action. |
| Library and packages | Series, subject and language organization; metadata namespace/section validation; refreshed inventory on return. Publication index format 5 and catalog fields version 2 prevent reuse of stale interpretation. |
| Standalone audio | Local MP3/M4B playback with source-time slider, 15-second skips, speed, embedded chapter markers and independent resume. EPUB and audiobook session ownership is coordinated. Playback requires an explicit Play action and remains foreground-only. |
| ABZ | Local archive track lists, UTF-8 M3U/M3U8 ordering or numeric fallback, visible missing/unsupported rows, selected-member extraction and stable per-member resume. One cache lease protects the file until its player and pending metadata work finish. The selected member is limited to 128 MiB. |
| CBZ | Indexed local comic reading with numeric page order, lazy image decoding, zoom/pan, page picker and separate resume. Encoded pages, source pixels and output thumbnail dimensions are bounded; rejected next pages preserve the current page. |
| OPDS | Native OPDS 1.2/2 subset with explicit URL/navigation/pagination and anonymous direct EPUB/MP3/M4B acquisition. Feeds are bounded to 256 KiB and downloads to 2 GiB. Download bytes remain in a private partial file until admission checks succeed. |

Contents exposes Find in Book, Bookmarks, and Notes & Highlights. Text selection exposes Highlight and Define. **Library → More** opens Audiobooks, Comics (CBZ), and Online catalogs.

The OPDS transfer queue performs parsing, writes, validation, disk synchronization and publication away from the main thread. Stop records cancellation immediately; chunked writes and finalization check that intent. Publication creates a destination without replacing an existing file, synchronizes both directories, then arbitrates completion against cancellation. Concrete cleanup/durability failures remain visible. Exact 2 GiB bounds are tested without allocating or downloading 2 GiB.

The ABZ integration was independently reviewed. Two lifetime-ordering findings were fixed before integration: the player is cleared before releasing its cache lease, and background metadata autoreleased objects drain before a stale completion can release that file.

These are bounded implementations. For detailed supported types, limits and remaining behavior, see [search](FULL-TEXT-SEARCH.md), [bookmarks](BOOKMARKS.md), [annotations](ANNOTATIONS.md), [audiobooks](AUDIOBOOKS.md), [ABZ](ABZ.md), [comics](COMICS.md) and [OPDS](NATIVE-OPDS.md).

## Combined verification

| Gate | Result |
|---|---|
| Host C regression suites | **11/11 passed**, compiled with `-O2 -Wall -Wextra -Werror`. |
| Offline Python OPDS tests | **2/2 passed**. |
| ARMv7 build | **144 native source files compiled and linked**. |
| Reproducibility | **144/144 objects and both signed/unsigned IPA archives matched byte for byte** across two fresh staging paths, including a path with spaces. No embedded staging paths were found. |
| Candidate versus reproduction | Candidate signed and unsigned hashes match the two fresh builds. |
| Package inspection | ZIP integrity passed; ARMv7 executable, bundle 0.14/build 14, minimum iOS 8.0, audio background declaration and code-signature load command confirmed. No bundled JavaScript/HTML interface, direct WebKit/JavaScriptCore/Cordova linkage, or UIWebView/WKWebView symbols found. |
| Native fixtures | Compiled into the candidate; **not executed on a device**. |
| Physical acceptance | **Pending**. |

The portable suites cover listening policy, SMIL, source search, package structure, bookmark/annotation SQL, rendered-find limits, audiobook time bounds, catalog fields, OPDS policy/publication, comic policy and ABZ playlists/order/budgets. The listening suite reports 53 checks and SMIL reports 88; other suites are recorded as suite passes rather than an invented combined assertion count.

The reader UI native launch gates the offline OPDS subreport as well as search, bookmark and annotation assertions. Dedicated `--verify-native-comics` and `--verify-native-abz` launches use private fixtures and isolated state, skip the ordinary EPUB/reading database, and disable ordinary library controls. The reader UI procedure requires both its main EPUB and timed-to-text companion; the [verification guide](VERIFICATION.md) records the exact generation requirement.

## Artifact and reproduction

Candidate on the dev runtime:

```text
/home/pharshid/workspace/minstrel-builds/reading-v14-cloud-20261209/MinstrelText.ipa
```

- Size: **908,557 bytes**.
- Signed SHA-256: `4eb044a2be9797b4f0dd673f604d77856f4ecd716511fb088ac2b18ced435f3c`.
- Unsigned SHA-256: `cb0413d99a225615c1055135254487cbb57585b9a6dc73d7a9336d5112e76091`.
- Full host/build output: `validation.log` beside the IPA.
- Package inspection: `package-checks.json` beside the IPA.

From the repository root, with the documented host development dependencies:

```sh
CFLAGS='-O2 -Wall -Wextra -Werror' \
  python3 tools/ios8/full-native/tests/run-host.py \
  --build /path/to/new-dedicated-output --repro
```

This dev host used `SQLITE_FLAGS='-I/tmp/minstrel-sqlite-host -l:libsqlite3.so.0'` because its ordinary SQLite development header was absent. Only the matching SQLite header was supplied for the host checks, not the full Apple SDK include tree.

## Device and remaining work

Read-only capability checks found no connected iPad: `idevice_id -l` returned exit 255, usbmuxd was inactive with no socket, and USB enumeration showed root hubs only. Historical 0.13 passes have not been carried forward as 0.14 results.

The next device pass must exercise both EPUB audio backends, search/bookmark/annotation UI, dictionary and share sheets, MP3/M4B/ABZ lifecycle and real codecs, CBZ touch/zoom/rotation, live OPDS transport/cancellation/low storage, migrations, VoiceOver, sustained memory use, process restart and reboot persistence. Target-filesystem directory synchronization and old-system TLS remain unverified.

Modern parity also still requires broader EPUB/layout/script fidelity, audiobook background/lock-screen integration and cross-track continuity, richer comic/library behavior, authenticated/resumable catalog acquisition, portable annotation import, localization/custom fonts and wider accessibility. The [roadmap](ROADMAP.md) separates these feature gaps from acceptance work.

The user selected **Storyteller on dev** as the server target during this session. Server deployment is separate from this binary. This candidate's OPDS client is anonymous and does not implement Storyteller authentication or progress synchronization; a running server alone does not close that client gap.

## Collaboration

The session capability retry confirmed cloud GPT subagents were available. Three workers ran concurrently alongside the coordinator, the session's maximum of four active agents. Work was isolated in Git clones and integrated into the main branch after focused review. Cloud workers delivered annotation/selection features, bookmark/navigation fixes, audio/catalog changes, ABZ, CBZ, OPDS and independent integration reviews. The coordinator performed the combined validation recorded above.
