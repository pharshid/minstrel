# Milestone 0.17 — remembered sessions and Windows access

Recorded 9 December 2026. **Development candidate: 0.17. Installed reader: 0.14.**

The candidate adds explicit opt-in device-only Keychain storage, keyed by canonical HTTPS origin and bundle-specific service. The login screen allows resume or forget of a remembered account; resume verifies the current server identity before catalog access. Sign-out and verified 401 invalidate the active session and remove its matching remembered token, without removing a newer replacement session. No password, plaintext token file, preferences-based credential storage, or automatic login is introduced.

## Actual device limitation

The isolated test bundle received Security.framework OSStatus -34018 on its initial Keychain query. This legacy signing environment therefore does not currently permit remembered sessions. Four schema, scoping and safe session-only fallback assertions passed; actual Keychain add/read/update/delete and cross-process persistence remain unaccepted. No entitlement or device security policy was weakened. Proper supported app signing and subsequent Keychain validation are required before promising persistent login.

## Verification

Binary source: 435d205445d1bc49c85a071420dc0f0200fafd25.

| Gate | Result |
|---|---|
| Host C suites | 12/12 |
| Offline Python OPDS | 2/2 |
| Reproducibility | 147/147 native objects and both IPA variants identical |
| Isolated iPad reader | 55/55 |
| OPDS/authentication | 47/47 |
| Edition/position model | 25/25 |
| Keychain fallback | 4/4; actual storage unavailable |

The isolated validation app had the same executable as the ordinary IPA and was removed after testing. The installed 0.14 database is byte-identical across validation, integrity passed and all three existing position rows remain. The ordinary reader was reopened.

Normal IPA: ~/workspace/minstrel-builds/storyteller-keychain-v17-20261209/reader/MinstrelText.ipa (963,212 bytes).

Signed SHA-256: f7b632dc392b3fb94ee69a6fd50db1a108c88bde2b3a471804e3a5204548eab8.

[Machine-readable evidence](tests/evidence/0.17-storyteller-results.json).

## Windows access and server onboarding

Controlled forwarding tests demonstrated that larger direct Windows loopback responses stall while paced 1 KiB writes succeed. A dedicated loopback-only systemd service forwards 127.0.0.1:18080 to the unchanged HTTP backend on 8001. It is active and enabled, with bounded connections and no request-data logging. Setup HTML, compressed response and all 23 referenced static assets passed Windows-side checks. After the fix the server contained one registered administrator, and SQLite integrity passed. The assistant did not create that account or acquire its credentials. The latest Windows-side login recheck was blocked by a WSL interop timeout; Linux relayed login returned HTTP 200.

Windows browser entry: http://127.0.0.1:18080.

The separate HTTPS gateway at 127.0.0.1:8443 remains healthy and private. No iPad-reachable listener, certificate trust installation, or firewall changes were made. Live iPad sign-in/acquisition and production position API actions remain pending.
