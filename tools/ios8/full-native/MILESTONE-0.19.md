# Milestone 0.19 — position transport and live iPad TLS

Recorded 9 December 2026. **Development candidate: 0.19. Installed reader: 0.14.**

The candidate adds a bounded one-shot position operation. It verifies the bound account and publication, rehashes the local file off the main thread, obtains current authenticated book details, validates the full remote file hash and ETag using an exact one-byte If-Range request, and repeats edition details and local identity checks before position requests. It supports explicit GET and POST of verified sentence proposals. A 409 retrieves the current remote position without overwriting it. Missing positions, rejected credentials, redirects, stale editions, cancellation and unknown POST outcomes are distinguished. Proposal timestamps are preserved. Remote envelopes are returned with the current local edition proof for subsequent reader preview and application.

This is not yet a production reader action: reader pull/publish UI and preview/commit integration are still pending. No automatic synchronization or retry is introduced. The server exposes no atomic edition comparison or revision compare-and-set across these requests.

## Verification

Binary source: dead46ef45958d5e7a1922f153d9c0c7fff819e2.

| Gate | Result |
|---|---|
| Host C suites | 12/12 |
| Offline Python OPDS | 2/2 |
| Reproducibility | 150/150 native objects and both IPA variants identical |
| Isolated iPad reader | 57/57 |
| OPDS/authentication/acquisition | 55/55 |
| Edition/position model | 25/25 |
| Acquisition metadata/binding model | 8/8 |
| Position transport | 24/24 |
| Keychain fallback | 4/4; actual storage unavailable |

The position transport checks exercise actual delegate state transitions using synthetic responses without issuing network requests. They cover exact requests, pre/post edition detail, one-byte range, hash and format mismatch, remote account and locator validation, publication timestamps, empty 204, 409 retrieval, cancellation, lost POST response, redirects, 401 and local replacement.

The isolated app used the identical executable as the normal IPA. It was removed, and the original 0.14 reader reopened. The real schema-5 database was byte-identical before and after the tests, with integrity and all three existing position rows preserved.

Normal IPA: ~/workspace/minstrel-builds/storyteller-sync-v19-20261209/reader/MinstrelText.ipa (1,012,584 bytes).

Signed SHA-256: 124f3c5c5f3f8fe75a718d1aa97634a157027f7cb79831d59e76018aeb769213.

[Machine-readable evidence](tests/evidence/0.19-storyteller-results.json).

## Live private endpoint

The real iPad received an active Wi-Fi IPv4 address, 192.168.137.94, on the Windows hotspot at 192.168.137.1. A fixed-destination, single-source Windows relay exposes only port 18443 on that interface. The dev-side services are loopback-only.

The initial TLS error -1200 was traced to an actual cipher mismatch. The separate OpenSSL bridge supports TLS 1.2+ with ephemeral ECDHE and AES-GCM or legacy AES-CBC with SHA-2 MACs, and re-encrypts to a verified Caddy upstream. The main gateway retains its original TLS configuration. The actual iPad negotiated TLS 1.2 ECDHE-RSA-AES128-SHA256, and TLS 1.1 was rejected.

The physical iPad diagnostic returned HTTP 200 and healthy JSON at https://192.168.137.1:18443 when explicitly validating the existing development CA for that hostname. Normal system certificate trust still returned -1202. A removable profile containing only the public root certificate was sent through the normal interactive installation API; its installation is not confirmed. No silent install, supervision, firewall or PowerShell policy change was used. Installation adds device-wide trust and requires the user's approval.

The Windows relay is session-local; Linux relay units are not enabled at boot. Revalidate hotspot addresses after reconnecting.

Next gates: approved system trust, real device-code authorization, authenticated download of Native Timed Plain Fixture, reader action/preview integration, and live two-way position/conflict acceptance. The ordinary installed reader has not been upgraded.
