# Milestone 0.21 — Storyteller wire-date compatibility

Recorded 9 December 2026. **Development candidate: 0.21. Installed reader: 0.14.**

The first live 0.20 attempt completed normal-system-trust HTTPS device authorization after explicit user browser approval, verified the account, loaded the authenticated OPDS feed and found exactly one acquisition for the generated fixture. It stopped before durable publication because the file response did not pass metadata verification. No position request or write was attempted. The server position table remained empty and database integrity passed.

Review of the deployed web-v2.14.23 source identified a wire-format mismatch: the file route sets Last-Modified using JavaScript Date.toISOString(), including fractional seconds, whereas the reader required an HTTP IMF-fixdate. The 0.21 candidate accepts the exact canonical UTC ISO-8601 representation with three fractional digits in addition to IMF-fixdate. It retains the whole-second stat fingerprint comparison, length, ETag, full SHA-256, range and repeated edition checks. Malformed, normalized, wrong-second and alternate timezone strings are rejected. The full-download and range state-machine fixtures now use the actual deployed source's ISO representation.

## Verification

| Gate | Result |
|---|---|
| Host regression suites | 14/14 |
| Reproducibility | 151/151 native objects; signed/unsigned IPA identical |
| Offline native reader | 57/57 |
| OPDS/authentication/acquisition | 55/55 |
| Edition/position | 25/25 |
| Acquisition binding and wire dates | 11/11 |
| Position transport | 24/24 |
| Keychain fallback | 4/4; actual storage unavailable |
| Live authorization/account verification (0.20) | Passed |
| Live OPDS/fixture discovery (0.20) | Passed |
| Live corrected acquisition and positions (0.21) | 11/11 passed |

Binary source: e643885893c5c4b8c96664f1aca939cad97bc2be.

Normal IPA: ~/workspace/minstrel-builds/storyteller-live-v21-20261209/reader/MinstrelText.ipa (1,028,352 bytes).

Signed SHA-256: d2de67fef7edaf5d095120bf89316840d541d80a32e4219f5d785b8b869c98c6.

The ordinary installed reader's schema-5 database remains byte-identical to the snapshot before the first live attempt, with SQLite integrity and all three existing position rows preserved. The isolated 0.21 validation bundle was removed after the successful live run. The ordinary 0.14 reader was reopened. The transient session was invalidated in memory at test completion and was not persisted; server-side credential revocation was not tested. No user password, device code or bearer credential is recorded in repository evidence.

[Final acceptance evidence](tests/evidence/0.21-storyteller-results.json) · [Earlier pending checkpoint](tests/evidence/0.21-storyteller-pending.json).

Production reader pull/publish UI remains outstanding. The live harness changes only the synthetic fixture's server position if it was initially empty, and never modifies the ordinary reader's database. The fresh authorized run completed successfully after the wire-date correction.

## Live acceptance result

The user approved the new device code. The physical iPad completed all eleven live assertions using normal system certificate trust and the existing Storyteller 2.14.23 account. Run ID: 1C736DEA-4842-4C02-B59F-FE49AC57AEE0.

- Device authorization/account verification and protected OPDS discovery passed. Exactly one matching acquisition was found.
- The 15,479-byte EPUB was downloaded through the real authenticated transfer, checked against the exact edition and full-file SHA-256, durably published and associated. Independent USB readback matched the server fixture byte-for-byte.
- The native renderer resolved the expected spoken SMIL fragment in Book/reader.xhtml. The initial position GET returned no position.
- The real POST returned HTTP 204. A GET read back the exact locator and original timestamp 1796818294391. A deliberately older proposal returned HTTP 409, and the newer position was retrieved unchanged.
- Both preview transformations preserved the unselected independent local anchor in memory. The ordinary database was never edited by the harness.
- Independent server SQLite readback confirmed exactly one position row, matching the accepted synthetic-book proposal, and integrity OK. That synthetic position remains on the server as the acceptance result.

The installed reader remains 0.14; its schema-5 database and all three position rows were preserved byte-for-byte. The validation app and its temporary copies were removed. The current live acceptance is limited to this designated fixture. Production reader actions, local commit wiring, usable secure session persistence, broader content and extended lifecycle testing remain outstanding.
