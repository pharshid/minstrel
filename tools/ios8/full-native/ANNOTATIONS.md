# Personal highlights, notes, and dictionary lookup

The native reader now supports personal highlights and optional notes in its selectable-text view. Open **Select text** from the reader actions, or touch and hold a passage; select text, then choose **Highlight**. Saved passages are available under **Contents → Notes & Highlights**. Choose a record to open its passage, edit its note, or delete the highlight. Clearing a note keeps its highlight.

Colors appear in the selectable-text view. They are not yet drawn over the paginated or scrolling Core Text reading surface. Opening a saved passage presents that chapter's selectable view and leaves the underlying reading location and narration location intact. Follow narration is disabled once a valid saved passage opens, so narration cannot move the reader underneath it.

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

## Verification

`tests/bookmark-sql.c` runs against host SQLite. It checks annotation migration rollback on an index-name conflict, a locked migration, reopen persistence, duplicate rejection, invalid negative ranges, book-scoped update/delete, the 1,000-record boundary and recovery after deletion, and preservation of existing bookmark and independent reading/listening fields. The test uses the same SQL macros as the app.

`RBReadingPositionValidation` adds device-side assertions for composed characters and surrogate boundaries, known UTF-16 SHA-256 output, changed surrounding text, persisted annotations, duplicate/invalid writes, scoped edits/deletes, and bounded dictionary selections. These assertions are compiled into the candidate; they have not been executed on the physical iPad in this cloud session.

Remaining device acceptance covers selecting and highlighting text with VoiceOver, alert dismissal and note editing, reopening passages from another chapter while narration plays, persistence after app restart, appearance/reflow identity, and installed/missing dictionary behavior. Rich note editing, export, and highlights on the main Core Text reading surface remain separate work.
