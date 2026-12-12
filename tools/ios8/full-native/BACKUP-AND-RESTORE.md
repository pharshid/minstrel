# Recovering books and reading data

## Pick the data you need

| To preserve | Use | Contents |
|---|---|---|
| The actual EPUB | **Library → Sources → Book backups** | An unencrypted `.mtbook` file with a copy of the EPUB and a SHA-256 checksum |
| Reading data for an open EPUB | **More → Backup & restore → Save a local backup** | A new `.minstrel.json` snapshot in Documents |
| A chosen passage, vocabulary or notes | **More → Vocabulary & export** | Shareable text and versioned study JSON |
| Original raster illustrations | **Library → details button → Select** | Select up to eight, tap the action button and confirm **Save originals to Documents** for a new folder. JPEG, GIF and PNG are supported. SVG sharing uses a rendered preview. |

Copy the files you want to keep off the iPad with iTunes File Sharing. Local backups are unencrypted. Anyone who can read the files can read their contents. A checksum detects accidental damage. Obtain backups only from a trusted source.

## Restore a book and its positions

1. Copy the `.mtbook` and `.minstrel.json` files to the app’s Documents folder. Open **Book backups**, choose the verified book and restore a copy. Existing files are preserved. An unchanged copy of the original EPUB also works.
2. Open that edition and pause narration. Choose **More → Backup & restore**, then preview the local JSON file. The reader checks the full EPUB digest, package, occurrence, chapter, text fingerprint and surrounding context. A verified source location is included when an exact correspondence exists. The audio cue must match the resource, fragment and media time.
3. Choose **Restore reading position** or **Restore listening position**. Restore each separately if you need both. Reading turns off Follow. Neither choice starts playback. Reopen the backup screen before the second change.
4. Choose **Review study records** to preview a separate additive import. Review unresolved locations and duplicate records. Saved illustration paths can be added separately. The appearance option applies supported style settings only. Import missing fonts separately.

The JSON format is version 1 with a version 2 study export. A snapshot is limited to 8 MiB and 3,000 study entries. A different edition or unmatched text needs review. The reader never guesses a passage by percentage. Workspace-only notes and fixed-page focal points remain local to the workspace.

## One HTTPS resource per book

Use a private WebDAV endpoint that supports GET and conditional PUT at a specific file URL. The server and certificate chain must be compatible with the iPad’s system TLS implementation. Do not put credentials in the URL. The screen accepts an optional account and password for this session. Disconnect or close the screen to release them.

1. Choose **Review a personal server backup** and enter the file address. Review downloads the current snapshot. A missing file permits a create-only upload. An existing resource without a strong ETag is read-only.
2. Inspect the preview. Restore individual local positions or review the separate study import as needed. An upload sends this iPad’s positions and a merged study snapshot. Review the counts and the destination before confirming. Competing study edits require a choice. Keep a separate local snapshot before reconciling multiple devices.
3. **Upload** uses the reviewed ETag or an exclusive creation condition. A prior server copy is retained locally before replacement. A server conflict requires a fresh review. In the case of a lost acknowledgement, refresh before retrying. An exact payload match resolves an already completed upload. A retry of a pending body requires the same prior revision and write condition.
4. **Disconnect** leaves local data and pending uploads on the iPad. **Delete server copy** is a separate confirmed operation using the reviewed ETag. This operation preserves a local copy.

New snapshots contain explicit study deletion records. Missing rows alone never signal deletion. Illustration collections combine by addition. A local restore does not propagate deletions automatically. Server addresses, account information, downloaded files, caches and imported font binaries are excluded from the snapshot. Offline upload records stay in Application Support, scoped by edition, address and account. This is a manual backup and review workflow. It does not publish on every page turn.

Storyteller uses its own shared-sentence workflow. The WebDAV snapshot file is independent of that account.
