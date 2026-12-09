# Milestone 0.18 — verified read-aloud acquisition

Recorded 9 December 2026. **Development candidate: 0.18. Installed reader: 0.14.**

The candidate adds a production acquisition path for the exact signed-in Storyteller read-aloud file route. The transfer obtains bounded book details (2 MiB limit) before downloading, requires the current account and book UUID, aligned/nonmissing read-aloud format UUID and matching stat fingerprint, checks the complete file response's length, Last-Modified, ETag and X-Storyteller-Hash, and hashes the staged EPUB with the existing bounded SHA-256 model. It repeats the book details request and rechecks staged-file identity before durable publication. Bound transfers reject redirects. Other acquisition paths remain unchanged.

A token-free, private JSON association candidate is saved per downloaded filename. It is not authoritative proof of the current edition: future position operations must reverify the actual local bytes and live server edition. If saving the record fails, the already published verified EPUB remains readable with an explicit unbound warning. Production shared-position requests and UI are not implemented yet.

## Verification

Binary source: 0bf846c48925ced179a801c85bc1bfc1b4d449af.

| Gate | Result |
|---|---|
| Host C suites | 12/12 |
| Offline Python OPDS | 2/2 |
| Reproducibility | 149/149 native objects and both IPA variants identical |
| Isolated iPad reader | 56/56 |
| OPDS/authentication/acquisition | 55/55 |
| Edition/position model | 25/25 |
| Acquisition metadata/binding model | 8/8 |
| Keychain fallback | 4/4; actual storage unavailable |

The initial device test crashed on the legacy Foundation behavior when a missing hash header was assigned as a nil dictionary value. Explicit header validation corrected this, and a fresh device run passed all checks. Native direct-delegate fixtures exercise pre/post detail sequencing, independently hashed EPUB bytes, missing/malformed headers, changed editions, cancellation, redirects, durable publication and binding readback. These are not live HTTPS acquisition results.

The isolated app used the identical executable as the normal IPA. It was removed after testing and the original 0.14 reader reopened. The real schema-5 database was byte-identical before and after the tests, with integrity and all three existing position rows preserved.

Normal IPA: ~/workspace/minstrel-builds/storyteller-acquisition-v18-20261209/reader/MinstrelText.ipa (990,229 bytes).

Signed SHA-256: 8e866d0b99e28fc6cff011e1f656284d73df13c17a5bd7935cedbabb7a526557.

[Machine-readable evidence](tests/evidence/0.18-storyteller-results.json).

## Live server test library

The existing Storyteller server now has a dedicated reference-mode watch rule for /data/minstrel-validation-library, configured using its supported configuration file and an optional Compose overlay. A first root-level import was skipped; placing the fixture in its own folder triggered successful import.

- Title: Native Timed Plain Fixture.
- Status: ALIGNED, not missing.
- Book UUID: 3f8c2495-40f3-468f-b143-264b6f5322e2.
- Read-aloud format UUID: fdc4bc7c-52b9-47d1-ba14-282e46d69b5f.
- EPUB: 15,479 bytes, SHA-256 bd91e78b36f5bd81bbcb11ec6e6f716b52899a83bf1f9b157d4f25a5e97b1eb0, byte-identical to the generated source fixture.
- Controlled recreation: healthy, one existing administrator, database integrity OK. No personal publication imported.

A consistent pre-import database backup and import receipt remain under the deployment's evidence/minstrel-validation-library-20261209 directory. Windows browser entry remains http://127.0.0.1:18080.

## Network and remaining gates

The isolated validation bundle includes a diagnostic that reports active Wi-Fi IPv4 addresses and can test a specified HTTPS server's health route using normal system trust. A separate diagnostic-only mode can evaluate an explicitly supplied public development root and the exact hostname, without modifying trust stores. It sends no account credentials.

The actual device Wi-Fi diagnostic returned no active IPv4 address. No live iPad HTTPS request was performed, no LAN listener was started and no trust setting changed. Connect the iPad to a suitable private Wi-Fi network, then establish a scoped reachable endpoint and confirm normal system certificate trust. Live browser approval, authenticated acquisition of the test edition, current-edition revalidation, and manual pull/publish remain outstanding. Keychain access remains blocked by -34018 in this signing environment.
