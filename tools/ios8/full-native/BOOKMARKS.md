# Native reader bookmarks

Bookmarks capture the displayed reading location independently of narration. In an open EPUB, tap **More (•••) → Bookmarks → Add Bookmark**. VoiceOver names the More button **Reading tools**. The first time, **No bookmarks yet** appears above the Add Bookmark row once the chapter is ready.

To return, open **More → Bookmarks**, select the saved excerpt and choose **Jump to Bookmark**. A checkmark identifies a bookmark at the current location. You can also choose **Delete Bookmark** or **Cancel**.

## Stored location and migration

Each bookmark contains the durable book key, the publication-relative chapter path, an exact UTF-16 text anchor, a short excerpt, and its original creation time. The anchor and excerpt use composed-character boundaries. The chapter text, rather than a page number or narration timestamp, defines the location.

Schema 4 introduced the independent `bookmark` table and location-uniqueness constraint. Schema 5 adds annotations without rewriting bookmarks or reading/listening positions. The migrations check SQLite return codes and roll back failed transactions; unsupported future schema versions are refused before migration. Bookmarks can be added before any resume position exists.

Adding the same book/chapter/anchor again returns the existing record and preserves its timestamp. Lists use descending creation time and identifier for deterministic ordering. Deletion is scoped to the book and exact location and is idempotent. Prepared statements bind user text. Store errors are shown in the bookmark list, and bookmark edits do not change catalog last-read time.

## Navigation behavior

Capture is unavailable while the displayed chapter is changing. The action rechecks the publication and chapter generation before saving, so a delayed Add action cannot capture a different location.

A jump resolves the saved chapter in the current publication and verifies the excerpt at the saved offset. Cross-chapter rendering is staged before the current display changes. Only a successfully verified destination enters manual reading and disables narration following; the independent audio position and playback state are preserved. The exact bookmark anchor is recorded after layout and persisted on both same-chapter and cross-chapter jumps.

A missing chapter, invalid offset, changed excerpt, or stale navigation completion leaves the previous reading location intact. An unavailable bookmark remains deletable. Typography that changes the underlying rendered characters can invalidate an old excerpt; the reader does not guess another occurrence of the same words.

## Verification

The host SQLite regression in `tests/bookmark-sql.c` runs through `tests/run-host.py`. It covers migration rollback and locking, unique locations, deterministic ordering, reopening, book-scoped deletion, and preservation through the annotation migration.

The native store validation adds repeated-save, invalid-offset, Unicode, reopen, and deletion checks. Native UI validation now gates exact persisted anchors for same- and cross-chapter jumps, preservation of independent paused listening, and failure without changing the existing reading/follow state. These UIKit checks compile into the candidate but require the physical iPad to execute.

The original 0.14 candidate left physical acceptance pending. Repeat these checks on the candidate under test.

1. Add, reopen, jump, and delete in both scrolling and paged layouts, including app restart.
2. Change font size and physically rotate; verify that the saved character remains visible and survives the next position save.
3. Jump while narration plays in another chapter; check audible continuity and that follow stays disabled.
4. Exercise missing/changed text, rapid navigation during loading, repeated taps, cancellation, and database error feedback.
5. Check VoiceOver labels, focus, selection, and the final empty state.

Personal range highlights, editable notes, dictionary lookup, and their separate text validation are described in [ANNOTATIONS.md](ANNOTATIONS.md).
