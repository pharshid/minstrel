# Milestone 0.15 — Storyteller device authorization

Recorded 9 December 2026. **Development candidate: 0.15. Installed ordinary reader: 0.14.** The 0.15 binary passed host regressions, reproducibility checks, and offline native reader/OPDS assertions in an isolated validation app on the physical iPad mini 1 (iPad2,6, iOS 8.4.1). Live authentication and progress synchronization remain unvalidated or unimplemented.

## Implemented scope

The target is the deployed Storyteller web-v2.14.23 source, commit `deb8bbf4fcdcbb17fe05a19807da4b70304455ad`. Its OPDS routes accept an authenticated bearer session through the permission wrapper. Minstrel uses the existing native OPDS parser, transfer limits, cancellation and durable-publication pipeline.

In the 0.15 candidate, open **Library → More → Online catalogs → Storyteller**:

1. Enter a complete HTTPS origin (DNS hostname or IPv4 address, with optional port). The initial scope does not support IPv6 literals or server subpaths. Do not enter credentials, a query, fragment, or catalog path.
2. Minstrel posts to /api/v2/device/start and shows the returned short approval code and validated same-origin /device address. Enter that code in a browser signed into the selected Storyteller server. No password is collected by Minstrel.
3. Return to Minstrel and choose Check approval. It posts the device code to /api/v2/device/token, respects the bounded interval/expiry, handles pending approval and slow-down, and verifies the returned opaque bearer via GET /api/v2/user.
4. Explicitly continue as the displayed account. The OPDS v2 root opens with the scoped bearer. EPUB downloads use the established acquisition confirmation and validation path. Storyteller's audiobook-RPF ZIP format is not supported.
5. Sign Out clears the shared in-memory session and private catalog rows. Leaving the session's navigation stack also releases it. Downloaded books remain local.

The current session is intentionally not persisted to disk, preferences or Keychain. There is no password fallback, background polling, token refresh or server-side revocation flow. A verified HTTP 401 clears the session and requires another login. Sign Out is local sign-out, not server-side token revocation.

## Transport and validation

- All authenticated requests require the selected HTTPS origin, comparing its actual host and effective port. Ambiguous authority spellings, credential-bearing URLs, HTTP downgrades and foreign origins are rejected. Anonymous OPDS remains available.
- Device authorization uses bounded 32 KiB JSON responses, fixed endpoints, explicit request methods, no redirects and no cookies or credential-store retries. The platform's normal TLS trust checks remain in force.
- The authenticated OPDS context rebuilds fresh GET requests on allowed same-origin redirects. It never follows a cross-origin redirect with or without the bearer. Anonymous GET requests carry no bearer.
- The implementation is session-scoped and does not yet attach durable Storyteller edition/account metadata to downloaded books. It does not publish or retrieve positions.

## Build and device receipt

Source commit: `cd332634fea3d01ade84e44d5e2469cd289b138d`.

| Gate | Result |
|---|---|
| Host C regression suites | 11/11 |
| Offline Python OPDS tests | 2/2 |
| ARMv7 native sources | 145 compiled and linked |
| Reproducibility | 145/145 objects and both IPA variants identical |
| Native reader UI | 52/52 top-level boolean assertions |
| Offline native OPDS and Storyteller | 47/47, including 20 new authentication/request-scope assertions |

The separate test bundle `local.dev.minstreltext.validation` used the exact same executable as the normal reader IPA. It was installed only after checking that its bundle ID was absent, and was removed after the fresh device report was exported. The ordinary 0.14 app's schema-5 reading database was byte-identical before and after the test; SQLite integrity passed and all three existing position rows remained. The ordinary reader was brought back to the foreground.

The native tests exercise synthetic response parsing, request construction, credential scope, redirect/cancellation callbacks, rejected sessions and transfer publication. They do not prove successful browser approval, live TLS interoperability, authenticated server acquisition, or manual login interaction.

Normal 0.15 IPA on dev: `~/workspace/minstrel-builds/storyteller-auth-v15-20261209/reader/MinstrelText.ipa` (935,100 bytes).

Signed SHA-256:
```
dd9c7b4beceb02f93024f0d829a947731c657b5eaf1f1a1c051621e9e3754ccc
```

[Machine-readable results](tests/evidence/0.15-storyteller-results.json). Raw reports, private ordinary-database snapshots, build logs and validation IPA remain outside the repository in the dev build directory.

## Live setup prerequisites and next gates

Storyteller remains healthy on dev at 127.0.0.1:8001. A read-only count confirmed zero users; no administrator identity or credentials were created automatically. The deployment remains loopback-only.

Complete the initial administrator setup through the existing private SSH-tunnel procedure in [STORYTELLER-DEV.md](STORYTELLER-DEV.md), enable OPDS as needed, and establish an explicitly chosen private HTTPS address reachable by the iPad. Its certificate and TLS configuration must validate on iOS 8.4.1. No listener was exposed, certificate trust modified, or TLS validation weakened during this milestone.

Once those prerequisites are met, verify the real device-authorization browser flow, catalog browsing and a downloaded test edition end to end. Persistent account sessions, verified edition binding, portable location mapping and conflict-aware synchronization remain separate work. The server stores one shared location per account/book, while Minstrel must continue preserving its two independent local positions.

See [the integration contract](STORYTELLER-INTEGRATION.md) and [remaining work](ROADMAP.md).
