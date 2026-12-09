# Milestone 0.22 — reader-facing Storyteller synchronization

Recorded 9 December 2026. **Development candidate: 0.22. Installed ordinary reader: 0.14. Automated isolated physical-device UI acceptance passed.**

Contents exposes Storyteller Sync for an EPUB with a saved acquisition association. The reader reuses the process-local Storyteller account from OPDS or invokes the ordinary browser-approved device flow. Manual pull revalidates the edition and previews the exact narrated sentence. Separate reading and listening application commits SQLite first and preserves the unselected anchor. Applying listening saves the cue start without autoplay; explicit Play resumes that cue. Publication of a saved reading or listening sentence requires a distinct preview and confirmation. Stale reader context, conflicts and uncertain write outcomes are guarded. A bounded, token-free preference marker requires another pull after uncertain writes, keyed by server/account/book rather than edition.

## Verification

| Gate | Result |
|---|---|
| Host C suites | 12/12 |
| Offline Python OPDS | 2/2 |
| Reproducible native objects | 152/152 |
| Isolated reader UI | 77/77 |
| New reader synchronization UI | 20/20 (included above) |
| OPDS/authentication/acquisition | 55/55 |
| Edition/position | 25/25 |
| Acquisition binding and wire dates | 11/11 |
| Position transport | 24/24 |
| Keychain fallback | 4/4; actual storage unavailable |

The real iPad UI run exercised the Contents entry, account gating, saved pull-required preference reloading, remote preview, stale-preview rejection, store-first reading/listening application, no autoplay, explicit Play, publication confirmation and session cleanup. It used the real native rendering and position store with synthetic remote responses; no live position request was sent through the new controls. This complements rather than replaces the live 0.21 authenticated transport acceptance.

Binary source: 3dd5d9c0f355984edc1e8e962c8fb5c08dc6b140.

Normal IPA: /home/pharshid/workspace/minstrel-builds/storyteller-reader-v22-20261209/reader/MinstrelText.ipa (1,058,685 bytes).

SHA-256: 4c6cca613422295dd2e4a3fc28faa5d9ae80aed1648de0525f21e06c0062b63c.

Run ID: 6F799DE7-ED8E-4437-9F88-66B0A771AB12.

The normal and isolated validation IPA executables are identical. The ordinary reader database was backed up and confirmed byte-identical across the test, with schema 5, integrity OK and three existing position rows. The isolated validation app was removed and the ordinary 0.14 reader reopened.

## Post-restart recovery

USB pairing was approved by the user. An initial unpaced developer-image transfer timed out; the subsequent paced USB/IP transfer successfully mounted the signed iOS 8.4 developer disk image. The isolated 0.22 app installed successfully. The restarted private hotspot gateway was restored with the same restricted source address. The physical iPad returned HTTP 200 from its health endpoint using the already-approved system trust, without a trust override.

[Machine-readable evidence](tests/evidence/0.22-reader-ui-results.json).

Remaining: real-account acquisition and pull/publish through production reader controls, actual Keychain storage, broader publication and extended/manual physical-device acceptance, and an ordinary-reader upgrade. The live transport path remains accepted for the designated 0.21 synthetic fixture.
