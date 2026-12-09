# Milestone 0.23 — live production-reader acceptance candidate

Recorded 9 December 2026. **Candidate 0.23; ordinary installed reader 0.14. Live acceptance pending.**

The isolated harness reuses the ordinary device authorization and exact read-aloud acquisition path, then hands the verified generated publication and transient authorized session to the actual reader. A separate validation database is used. It invokes the real Contents entry, pull, reading-only and listening-only application, listening sentence preview and publication confirmation, subsequent pull and sign-out. It checks the independently known fixture hash, book and format UUIDs, existing exact shared sentence and timestamp before confirming a single synthetic publication. No automatic retry is used. This harness is compiled, not yet live-accepted.

## Verification

- 14/14 host suites; 153/153 reproducible native objects; identical normal/validation executable.
- Physical iPad: 77/77 reader assertions (20 reader sync UI), OPDS 55/55, position model 25/25, acquisition model 11/11, position transport 24/24.
- Keychain fallback passes; actual storage remains unavailable.
- The original schema-5 reader database was byte-identical with all three positions preserved.
- The 0.23 validation app remains installed; normal 0.14 was not replaced.

Binary source: 59cb75d9fe8f8dab89f34ce4ad9c9ff7ccb6a737.

Normal IPA: /home/pharshid/workspace/minstrel-builds/storyteller-live-reader-v23-20261209/reader/MinstrelText.ipa (1067792 bytes).
SHA-256: dcc235feef5a3f34f43be27612d869a24d1a8864e18270194574e0870aa6c209.

The automated launch and approval-code retrieval was blocked before execution. No new authenticated live reader result is claimed. The previous synthetic position remains the baseline. Use normal user-approved sign-in and do not bypass that restriction.

[Checkpoint evidence](tests/evidence/0.23-live-reader-pending.json).
