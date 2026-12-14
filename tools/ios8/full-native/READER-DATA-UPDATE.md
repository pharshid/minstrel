# Verified ordinary-reader development update

The caption and preview candidate uses the ordinary reader's existing
`local.dev.minstreltext` identifier and 0.39.1 / build 41 metadata. Its identity
is its package digest, not a version-number increase. This workflow applies
only that reviewed candidate to the already paired iPad2,6 on iOS 6.1.3.

## Save and capture the current state

Pause narration explicitly, then leave Minstrel Checks foreground. Backgrounding
alone does not pause narration. The tools do not kill the ordinary process or
manufacture an atomic snapshot.

Run `tests/reader_backup.py` with an existing private output parent, the exact
paired-device identifier, and explicit expected version/build. An optional
`--seed-dir` may point to a known prior private snapshot. Every reused seed file
must still match the current device's length and SHA-1; the copied host file is
independently read back and checked with SHA-256.

The capture covers these durable-data roots:

- `Documents`
- `Library/Application Support`
- `Library/Preferences`
- `Library/MinstrelTransfers`

It records absent roots and empty directories, checks file content and metadata
throughout copying, and compares whole-tree inventories before publishing a
complete manifest. It requires full app-container House Arrest access and does
not fall back to a narrower Documents-only copy. Caches, temporary files,
device-wide settings and Keychain are outside this backup's scope.

The two standard iOS links in Preferences are preserved as exact manifest
references, with their metadata. Their external targets are never read and no
host symlink is created. All other links and irregular entries are rejected.

Keep every snapshot, database, preference file, book and transfer artifact in
the private host directory. Do not put user data in source control or an
exported source archive. A failed capture retains partial files without a
complete manifest.

## Rehearse a host restoration

Run:

```text
python -B tests/reader_restore.py SNAPSHOT NEW_PRIVATE_OUTPUT --require-reading-store
```

The rehearsal verifies the manifest and all source files, creates an independent
raw copy, and performs SQLite recovery only on separate working copies. It
compares schema, typed rows, row multiplicity, database metadata, preferences and
all other file bytes. The exact native schema-5 reading store also undergoes the
existing recovery check. Each restored database is reopened twice. Originals
and raw copies are verified again before the final report is published.

This is a host restore rehearsal. It does not write data back to the iPad and
does not claim to prove a complete device restore.

## Install the reviewed package in place

`tests/reader_update.py` requires the completed snapshot, its linked successful
restore report, a new private output directory, and both reviewed IPAs:

| Role | SHA-256 |
|---|---|
| Caption/preview candidate | `29853234659dcf890e509934eab5b4a6d827c20180de2fb1c27d1ba2ddea5e0f` |
| Previously installed release for rollback | `c538ebdcc27ff9d7faee8f3921b6e10edba08b71d5389a59934cef3adc1a1a27` |

Both archives pass the ordinary iOS 6 delivery verifier. The updater retains
verified copies of both packages and sends the exact verified candidate bytes.
Immediately before installation it checks the paired-device binding, current
ordinary version and complete durable-data tree against the snapshot.

The operation is Installation Proxy **Upgrade**, using the existing classic
8192-byte upload implementation. It never uninstalls the app. A receipt records
the candidate digest and installer completion, which matters because this
development package retains the prior version/build numbers.

After installation, every durable-data file, byte digest, directory and recorded
link must match before the reader is opened. Modification times may differ.
The installer can recreate the two exact OS Preference link references; their
existing birthtime values may also change, and each accepted change is reported.
Missing or added metadata and every other metadata difference stop the gate.
This exception applies only to postinstall review, never to backup consistency.

A timeout or disconnected installation has an unknown outcome. Inspect the
receipt and current device state before any further action. The prepared update
cannot be reused automatically, and the tool never retries, launches or restores
data after an unverified outcome.

## Observe the normal reader startup

After a complete update receipt, use the existing ordinary-reader normal launch
path without validation flags. Require a fresh startup report with rendered text
and layout lines. Capture a fresh stable durable-data snapshot and compare it
with the preupdate snapshot using `tests/reader_preservation.py`.

The preservation checker uses independent SQLite copies and typed preference
values. It allows only source-defined startup effects: a fresh startup report,
the reopened position's save timestamp/implicit rowid, and explicitly named
derived catalog data. A changed timestamp must lie between fresh startup and
the captured database/WAL modification time, allowing only recorded time
precision (at most one second for classic AFC metadata). Declared reading and
listening fields, bookmarks, annotations,
completion intent, other durable records, preference values and publication
bytes must remain equal. Unexpected differences require specific review.

A startup report confirms a fresh rendered launch. It has no direct caption-mode
or ongoing playback-state field, so it is not sufficient by itself to claim
visual acceptance or continuous no-autoplay observation. Review a current screen
where available. Normal startup passes autoplay false; audio-session diagnostics
can additionally show whether playback activation was attempted before the
report was captured.

## Recorded ordinary-reader run

The [ordinary-reader update evidence](tests/evidence/0.40-reader-update.json)
records the exact candidate applied after the caption/preview retry. The full
prelaunch data comparison passed after separately reviewing the two recreated
system-link birthtimes. The original strict receipt remains retained privately.

The postlaunch checker also remains strict: it reported a relocated
`RBLastPublicationPath` and one recalculated `listening_text_anchor`. Review
verified the same relative publication bytes inside the current app container,
all other preference values, and the exact saved cue/resource/fragment/audio
offset against the EPUB's SMIL. Manual reading place, bookmarks, annotations
and durable catalog intent stayed equal. The zero-valued text anchor was
recalculated by restoration code unchanged from the prior release. Its new
value is inside the rendered chapter, but the exact native fragment-range
mapping was not independently measured. The evidence records this distinction
and does not turn the strict postlaunch result into an automatic pass.

The observed ordinary screen was the full-text reader, paused at the reported
passage. Caption presentation itself is covered by the exact-candidate native
component checks in the earlier retry evidence; an ordinary caption-pane
screenshot was not captured in this run.

## Scope of acceptance

This procedure verifies the selected development caption/preview update and its
data preservation. It does not finish the separate 0.40 release workstreams,
claim persistent Keychain availability, or replace physical interaction and
full release acceptance checks.

## Local Keychain reader update — 14 December 2026

The verified local-device candidate uses the exact existing reader bundle, build and version with its separate private Keychain group. It was built with the opt-in local signing option on the already-jailbroken iPad; no Apple profile or system tweak was installed. The updater reused the strict gate with the reviewed candidate digest `0a22a984379ff9a51ce99930f8724dcc04f7ba4b13a3c8ae3da1ecb8083a8bc4` and the installed caption reader rollback digest `29853234659dcf890e509934eab5b4a6d827c20180de2fb1c27d1ba2ddea5e0f`. A fresh full snapshot and independent host restore rehearsal passed for six files, 1,236,155,729 bytes, two SQLite databases and all 346 rows. Every durable file matched before ordinary launch. Normal startup rendered the saved publication with zero audio-session activation attempts. The first postlaunch snapshot stopped on a concurrent change; the final complete snapshot and separate review verified the only strict difference, a relocated RBLastPublicationPath pointing to the same book in the new app container. All other preference values and reading/listening fields were preserved. See [local reader update evidence](tests/evidence/0.40-local-keychain-reader-update.json). No real Storyteller session has yet been remembered.

## Local-Keychain and bounded-cache update — 14 December 2026

The ordinary reader was subsequently upgraded in place to the bounded-cache candidate using the same stable app-only Keychain group. A fresh complete six-file backup and independent host restore rehearsal passed before installation: 1,236,155,730 bytes, two SQLite databases, 367 rows and two restored reopens. The update receipt confirms all six files and bytes matched immediately before installation. Normal startup rendered 31,957 characters across 492 lines, with zero audio-session activation attempts. A complete postlaunch snapshot and strict comparison found one preference difference, RBLastPublicationPath. Independent review verified that it points to the same relative EPUB bytes inside the current app container; all other preference values and reading/listening fields were preserved. The strict report remains marked different; see [cache-reader update evidence](tests/evidence/0.40-cache-reader-update.json). No real Storyteller account or server position was modified.

The r3 atomic range-summary follow-up was then installed using another independent backup/rehearsal: six files, 1,236,155,728 bytes, two SQLite databases, 372 rows and two reopens. Normal startup rendered 31,957 characters and activated no audio session. The strict comparison again flagged only RBLastPublicationPath; independent review verified the current container, exact publication bytes, reading/listening fields and all other preference values. See [r3 evidence](tests/evidence/0.40-cache-r3-reader-update.json). No device restore or server position write was performed.
