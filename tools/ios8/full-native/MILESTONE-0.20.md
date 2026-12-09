# Milestone 0.20 — live authorization validation candidate

Recorded 9 December 2026. **Development candidate: 0.20. Installed ordinary reader: 0.14. Live acceptance pending.**

The previously requested removable Storyteller development root profile is confirmed installed. A fresh physical iPad HTTPS diagnostic returned HTTP 200 using normal iOS system trust, without a scoped CA override. The restricted hotspot endpoint and original server remain healthy.

The isolated validation bundle adds an explicit live test using the ordinary native device-code authorization controller, OPDS transport, verified acquisition path, native renderer and bounded position transport. It reports only the user-facing approval code while authorization is pending, never the device code or bearer credential. A foreground timer checks the ordinary exchange endpoint at its advertised interval. No approval is bypassed and no Keychain or plaintext session persistence is used.

The harness selects the designated generated read-aloud fixture via its exact book and format UUID and requires the independently known fixture SHA-256 before any position operation. It verifies the real rendered spoken fragment and reads the current remote position. If a position already exists, it is preserved. If the position is empty, the requested synthetic test publishes one sentence, reads back its timestamp, and tests rejection of an older proposal. The local preview checks use only in-memory test anchors. No ordinary reader position row is edited.

## Acceptance checkpoint

| Gate | Result |
|---|---|
| Host regression suites | 14/14 |
| Reproducibility | 151/151 native objects; signed and unsigned IPA identical |
| Offline native reader | 57/57 |
| OPDS/authentication/acquisition | 55/55 |
| Edition/position | 25/25 |
| Acquisition binding | 8/8 |
| Position transport | 24/24 |
| Keychain fallback | 4/4; actual storage unavailable |
| Real iPad normal system-trust HTTPS | HTTP 200 |
| Live device-code start | Passed; browser approval pending |

Binary source: 74b1a6b9f93cc521fcedaa629952d502c4df3cb1.

Normal IPA: ~/workspace/minstrel-builds/storyteller-live-v20-20261209/reader/MinstrelText.ipa (1,027,747 bytes).

Signed SHA-256: 8e2e23003d4e96de7b4230beb239ddea3f1ee8c54eefd3ccb3e396b1d7390f64.

The isolated app has the identical executable and remains installed and running for ordinary browser approval. The original schema-5 reader database was byte-identical across offline validation, with integrity and all three existing position rows preserved. Final live acceptance and cleanup remain outstanding. The production reader still lacks pull/publish action and preview-commit wiring.

[Pending evidence](tests/evidence/0.20-storyteller-pending.json).
