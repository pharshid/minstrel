# Personal highlights, notes, and dictionary lookup

Touch and hold a word on the book page, drag the handles over the passage, then choose **Highlight**. Alternatively, **More (•••) → Select text** starts a selection on the visible page. VoiceOver names the More button **Reading tools**.

Open **More → Notes & highlights**. Tap the quotation to open the saved passage. Tap **Edit note** beside the quotation to add or change a note, then tap **Save**. Clearing the note and saving keeps its highlight. Swipe left on a row and choose **Delete highlight** to remove the highlight and its note together.

Saved highlights appear in both the selectable-text view and the paginated or scrolling Core Text reading surface. Opening a saved passage presents that chapter's selectable view and leaves the underlying reading location and narration location intact. Follow narration is disabled once a valid saved passage opens, so narration cannot move the reader underneath it.

The main reader verifies all saved ranges against one chapter fingerprint and proves the selectable-to-rendered UTF-16 mapping, including length-preserving small-caps provenance. It merges overlapping ranges, caches the verified result until the chapter or saved records change, and indexes line bounds once per layout. Only visible rectangles are drawn, in one yellow shape layer with a 2,048-rectangle budget. This layer is independent of narration and transient Find highlights. Page turns, continuous scrolling, appearance changes, chapter changes, and successful annotation mutations refresh the geometry without moving either saved position.

## Location and storage contract

An annotation stores the durable book key, chapter path, UTF-16 start and length, exact quote, note, and a SHA-256 fingerprint of all selectable text in that chapter. Object replacement characters use the same single-character diamond replacement as the selectable view. The hash uses explicit little-endian UTF-16 bytes. Both endpoints must lie on composed-character boundaries.

A passage opens only when its chapter text fingerprint and exact quoted range still match. This prevents a repeated quote at the same offset in a changed chapter from being accepted as the old occurrence. A mismatch preserves the annotation and reports that the passage cannot be opened. No heuristic relocation occurs. The asynchronous chapter load also checks book identity, publication instance, chapter/render request generations, current appearance options, and the latest annotation request before presenting the result.

Schema 5 adds a separate annotation table and index in one SQLite transaction. Existing reading/listening snapshots and bookmarks are retained. Failed migrations roll back. Edits and deletions require both record identifier and book key. A duplicate highlight in the same chapter text is rejected with instructions for editing the existing note.

The local limits are 1,000 highlights per book, 4,096 UTF-16 units per selected passage, and 4,096 UTF-16 units per note. The insert limit is checked in the SQL statement; a failed write does not paint a new highlight or report success.

## Dictionary lookup

Select a word or short phrase and choose **Define**. Selection is bounded to 128 UTF-16 units and must contain whole composed characters. The reader checks `UIReferenceLibraryViewController.dictionaryHasDefinitionForTerm:` before opening the system definition view. If the device has no definition for that selection, the reader reports that directly. Dictionary availability and languages are supplied by iOS.

Apple API references:

- https://developer.apple.com/documentation/uikit/uireferencelibraryviewcontroller?language=objc
- https://developer.apple.com/documentation/uikit/uireferencelibraryviewcontroller/dictionaryhasdefinition%28forterm%3A%29?language=objc

## Export

Choose **More → Notes & highlights → Export** to create a UTF-8 JSON copy of this book's saved quotes and notes and open the iOS share sheet. Nothing is sent until the user chooses a destination in that sheet. The file includes the book title/local key, chapter paths, exact Unicode quotes and notes, UTF-16 offsets, and chapter fingerprints. Its location-scope field states that these are local selectable-text offsets, not cross-device compatible location identifiers. Export does not implement import, synchronization, or conversion to EPUB CFIs. The temporary file is removed after the share sheet completes or is canceled.

## Verification

`tests/bookmark-sql.c` runs against host SQLite. It checks annotation migration rollback on an index-name conflict, a locked migration, reopen persistence, duplicate rejection, invalid negative ranges, book-scoped update/delete, the 1,000-record boundary and recovery after deletion, and preservation of existing bookmark and independent reading/listening fields. The test uses the same SQL macros as the app.

`RBReadingPositionValidation` adds device-side assertions for composed characters and surrogate boundaries, known UTF-16 SHA-256 output, changed surrounding text, persisted annotations, duplicate/invalid writes, scoped edits/deletes, bounded dictionary selections, exact small-caps mapping, overlap merging, visible rectangle clipping and work limits, and Unicode JSON round trips. `RBReaderUIValidation` checks that adding and deleting annotations updates main-surface highlights without changing reading/listening snapshots or narration layers, and that highlights survive appearance and viewport changes. See the [0.36 milestone](MILESTONE-0.36.md) for recorded reader UI results. Record a fresh device run for each candidate.

Remaining device acceptance covers selecting and highlighting text with VoiceOver, alert dismissal and note editing, reopening passages from another chapter while narration plays, persistence after app restart, main-surface geometry in paginated and continuous modes (including mixed-direction text), appearance/reflow identity, installed/missing dictionary behavior, and share-sheet completion/cancellation. Cross-device import and synchronization remain separate work.
