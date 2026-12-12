# Study tools

In an open EPUB, touch and hold a word, then move the selection handles. Use the menu arrows to reveal additional actions. **Define** opens the installed iOS dictionary. **Save word** works even if no dictionary has a definition. These actions and the browser searches accept selections up to 128 UTF-16 units. **Highlight** accepts up to 4,096 units. **Listen from here** is available for synchronized passages.

**Web search** offers Google. **Wikipedia** uses the primary language in the device’s preferred language list. Review the selected term and destination before choosing **Open in browser**. The app builds an HTTPS query from the term alone. The browser may have its own cookies and history. Cancel to leave the selection on the device. **Share** offers the text alone or the text with the book title. Select a destination in the system share sheet.

## Review and edit

Open **More → Vocabulary & export**. VoiceOver names the More button **Reading tools**. The list is specific to the current book.

- **Words** shows saved terms. Tap a term to see the surrounding text, language, chapter, offset, personal definition or note, and most recent review date. **Edit word** changes the term, language, note or label. The original source quote stays attached. Each book can hold 1,000 vocabulary entries.
- **Review** shows new terms first, then terms last reviewed at least seven days ago. Tap **Mark reviewed** to record today’s date.
- **Highlights** and **Bookmarks** let you assign a text label. Search the current tab by label, term, quote, note or chapter. To change a highlighted note or open a bookmark, use **More → Notes & highlights** or **More → Bookmarks**.
- **Files → Check saved locations** checks every saved passage against the active edition. Tap an unresolved row to see its original quote and location.

## Transfer records

In **Files**, use **Export JSON** for another Minstrel Text installation or **Export plain text** for a human-readable copy. Both include all study records for this book, including private notes and reading context. The app removes its temporary export file when you finish or cancel sharing. The chosen destination controls any copies it receives.

For a JSON import, first open the target EPUB. Place an export in the app’s Documents folder through file sharing, or copy its JSON text. In **Files**, choose **Import from Documents** or **Import copied JSON**. The app reads the clipboard only when you choose the latter action. Review the source and destination titles and the status of each record. **Import** adds verified records after confirmation. A duplicate keeps the existing copy. Missing sections and changed passages remain unresolved and skipped. Keep the original file if you want to retry with another edition. Leaving an import partway through keeps records already imported. Repeating the import skips those records.

JSON transfers support up to 8 MiB and 3,000 records. The version 2 study format includes vocabulary, highlights, bookmarks, labels and stable IDs. The older version 1 Notes & Highlights JSON is accepted. Verification requires a matching chapter, UTF-16 range and quote. Words and highlights also require the same chapter text fingerprint. Bookmarks require the original rendered excerpt. A changed edition can leave some records unresolved.

## Verification

The native reliability suite uses isolated in-memory databases to exercise legacy import, Unicode selections, duplicate detection, changed editions, interruption recovery, review edits, deletion markers, query encoding and temporary-file cleanup. WebDAV transport tests use synthetic requests and HTTP responses. The merge fixtures cover independent edits, conflicts and explicit deletion. Run `tests/run-host.py` for the portable search and study SQL tests. A live personal server and an actual browser or sharing destination require separate interactive checks.
