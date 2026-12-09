# Native reader bookmarks

The native reader now has a first bookmark workflow: capture the visible text location, list bookmarks, jump and delete. Text selections, editable notes and range highlighting remain separate follow-up work. The workflow is implemented but has not yet passed physical-device acceptance.

## Capture and storage

In main.m, visibleTextAnchor already gets the current page start or the first visible DTCoreText line in scrolling mode. Capture that UTF-16 offset in the rendered chapter string, the displayed chapterPath from publication.chapterPaths, and the same durable book key used for reading positions. During audio follow, capture the text actually on screen. Reject capture while display is loading, the chapter is empty, or the offset is outside the string. Save a short excerpt starting at the anchor, expanding its ends to composed-character boundaries, for recognition in the list. Never derive an anchor from a page number, cue index or audio time.

RBReadingStore currently migrates independent positions and then stable keys through schema version 3. Add a migration immediately after those steps. On version 3, run the following in one transaction on the existing connection. Check every return code, roll back on failure, and propagate the original NSError. Skip the migration on reopen at version 4. Refuse an unsupported newer schema before running migrations.

```sql
BEGIN IMMEDIATE;
CREATE TABLE bookmark (
    id INTEGER PRIMARY KEY,
    book TEXT NOT NULL,
    chapter TEXT NOT NULL,
    text_anchor INTEGER NOT NULL CHECK (text_anchor >= 0),
    excerpt TEXT NOT NULL,
    created REAL NOT NULL,
    UNIQUE (book, chapter, text_anchor)
);
CREATE INDEX bookmark_list ON bookmark (book, created DESC, id DESC);
PRAGMA user_version = 4;
COMMIT;
```

Bookmarks must work before the first resume save. Keep them independent of reading_position, whose save uses INSERT OR REPLACE. Add main-thread store operations to add, list and delete. Bind values in prepared statements. For idempotent add, look up the unique location inside BEGIN IMMEDIATE and insert only when absent. A repeated tap returns the existing record and preserves its timestamp. List by book ordered by created DESC, id DESC. Delete by the bound book, chapter and anchor tuple. A repeated delete succeeds when already absent. Validate required strings and offset before binding. Surface busy, bind, step and commit errors to the reader. Bookmark edits must never update the catalog's last-read timestamp.

## Reader interaction

Implemented: Bookmarks is exposed from Contents. The native selection list supports adding the current visible location and selecting a saved record to jump, delete or cancel. Excerpts are captured at composed-character boundaries; cross-chapter jumps validate the saved excerpt before replacing the current display. The store and native validation include repeated-add, persistence-before-position-save and book-scoped deletion checks.

Remaining: Present a native list with Add Bookmark, chapter name and excerpt for each row, and an accessible delete action with confirmation. Show an empty state and keep the list usable after errors. Refresh after successful mutations. If the current location already exists, identify its row as saved. Disable Add while the display is changing.

For a jump, resolve the saved chapter against the current publication spine. Reuse the same-chapter rebuildPagesAtOffset: and cross-chapter displayChapter:anchor:completion: paths used by resumeReading. Treat the jump as manual reading, cancel pending automatic display, and disable playback follow without seeking, restarting or pausing audio. Carry the exact anchor through reflow and subsequent saves. Validate the offset against the newly rendered text before accepting the jump. If the chapter is missing or text has changed at the saved excerpt, report that the location is unavailable and keep the bookmark deletable. Stage cross-chapter rendering before replacing the current display so a failed jump preserves the prior reading position. Discard stale completions after book switches or subsequent navigation.

## Acceptance tests

1. Extend RBReadingPositionValidation with isolated temporary databases for a fresh installation and upgrades from legacy and v3 fixtures. After reopening twice, compare all resume fields, stable and legacy keys, and updated timestamps with the existing migration baseline. Open a future-version fixture and verify its version and data remain intact.
2. Add before any position save. Add twice at one location, add at a different offset and in a second book with identical chapter text. Verify exact row counts, original creation time, deterministic order on ties, book-scoped deletion, and persistence after close and reopen. Include apostrophes, emoji, combining marks, zero and negative offsets.
3. Hold a write lock on a second SQLite connection during migration, add and delete. Verify a visible error, no optimistic list change or partial migration, then release the lock and repeat successfully. Force a migration failure after table creation and verify rollback removes the table and preserves version 3.
4. On the iOS 8 ARMv7 target, use the existing plain and narrated reader fixtures. Add in both scrolling and paged layouts, change font size, rotate, terminate, reopen and jump across chapters. Verify the saved character falls on the displayed page or visible line and survives another position save. With narration playing in another chapter, verify cue progression continues and follow stays off after the jump.
5. Exercise a missing chapter, shorter text, changed excerpt, fast navigation during loading, repeated taps, and cancellation of deletion. Check VoiceOver labels, focus after deletion, list access from both reading modes and the final empty state. Ship the actions together after the store checks and device workflow pass.

## Implementation status

The store and schema v4 migration are implemented. The host SQLite check in
tests/bookmark-sql.c exercises rollback, locking, ordering, persistence and
book-scoped deletion. RBReadingPositionValidation includes native store checks
for repeated adds, invalid offsets, reopen and repeated deletion.

Contents now opens a native bookmark list. Add captures the visible text, and
selecting a saved row offers jump, delete and cancel. Cross-chapter jumps check
the excerpt before replacing the display. Physical iOS 8 ARMv7 acceptance remains open,
including executing the native validation, verifying reflow and listening
continuity, and exercising VoiceOver and the failure cases in steps 4 and 5.
