# Milestone 0.16 — Storyteller edition and shared-sentence foundation

Recorded 9 December 2026. **Development candidate: 0.16. Installed ordinary reader: 0.14.** The 0.16 binary retains the [0.15 authentication workflow](MILESTONE-0.15.md) and adds a bounded position model. It does not expose a production synchronization UI or make position API requests yet.

## Implemented model

- Canonical relative UTF-8 archive member URI encoding/decoding; rejects absolute paths, traversal, ambiguous separators, malformed UTF-8, nested escapes and query/fragment confusion.
- In-memory edition proof containing the authenticated server/account/book/format identity, server fingerprint and ETag, and independently supplied full-file SHA-256. Reads at most 2 GiB in 16 KiB chunks, supports cancellation, refuses symlinks, and checks file identity before/after hashing. Changes in local inode/stat identity or any bound remote identity invalidate the proof. Hash verification is not EPUB admission and is not yet attached to the download workflow or persisted.
- Reading/listening sentence locators require the actual prepared chapter's unique SMIL fragment, verified logical text and bounded rendered range. No arbitrary rendered-character-to-DOM mapping or percentage fallback.
- Remote previews check current edition/account/book and integer Unix-millisecond timestamp. The portable comparison model distinguishes older conflicts, equal-time different-locator conflicts, equivalent retries and newer positions. Proposal timestamps are supplied by the user-action caller and retained across retries.
- Snapshot preview changes only the selected anchor. For listening, the shared sentence resolves to its clip start, while the independent reading position remains. Reading preview preserves the existing listening tuple and exact offset. The caller's original snapshot is not mutated. A real host action must revalidate user intent, binding and prepared chapter before committing; no automatic playback is started.

## Verification

Source commit: 3695a014a0c8b35c08dd47768d43152d91579c88.

| Gate | Result |
|---|---|
| Host native C suites | 12/12 |
| Offline Python OPDS tests | 2/2 |
| ARMv7 compilation and link | 147 sources |
| Reproducibility | 147 objects and both IPA variants identical |
| Isolated physical iPad reader UI | 54/54 top-level boolean assertions |
| Offline OPDS/authentication | 47/47 |
| Edition and shared-position model | 25/25 |

The first link failed on the trimmed legacy SDK's missing strcmp export. The final implementation uses a bounded type comparison, and the fresh build and reproducibility checks passed.

Native validation includes repeated text, encoded Unicode paths, duplicate/stale fragments, unverified ranges, unsupported DOM/progression, non-millisecond timestamps, wrong account/book, local replacement, SHA-256 mismatch, symlink rejection, and preservation of the unselected anchor. The independent hash test uses the known SHA-256 of three synthetic bytes; actual EPUB rendering is separately verified by resolving the generated timed-plain fixture's real spoken sentence.

A new isolated validation bundle with an identical executable was installed on the iPad2,6 running iOS 8.4.1, then removed. The ordinary 0.14 reader's schema-5 database was byte-identical before and after the suite, with all three position records and SQLite integrity preserved. The ordinary reader returned to the foreground.

Normal IPA on dev: ~/workspace/minstrel-builds/storyteller-position-v16-20261209/reader/MinstrelText.ipa (953,652 bytes).

Signed SHA-256: ff2864b8b0da572b18f99402bd723d4445dde58d1a4569eb80c400f7499417f6.

[Machine-readable evidence](tests/evidence/0.16-storyteller-results.json). Raw reports and private database snapshots are outside the repository.

## HTTPS deployment

The existing Storyteller 2.14.23 server now also has a dedicated Caddy 2.6.2 reverse proxy bound only to 127.0.0.1:8443. Host TLS 1.2 and constrained P-256/RSA-SHA256 negotiation passed normal certificate verification. HTTPS health, setup HTTP 200 and anonymous books HTTP 401 passed. Windows localhost reaches both 8001 and 8443.

No administrator account was created. Initial form submission did not create a user; its automated retry was blocked. The unused generated credential file was removed. A pre-onboarding database snapshot is retained privately. The public development root certificate is at ~/workspace/storyteller-dev/gateway/Storyteller-Dev-Root.cer. No root trust installation, firewall change or LAN exposure occurred.

Complete administrator setup on the Windows host at http://127.0.0.1:8001/init. After selecting a restricted private endpoint, confirm the iPad's Wi-Fi address and trust policy. Actual iPad HTTPS, browser approval, live acquisition, persistent Keychain sessions and binding, and manual server position actions remain pending.

See the [integration contract](STORYTELLER-INTEGRATION.md) and [roadmap](ROADMAP.md).
