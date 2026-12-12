# Find in Book

In an open EPUB, tap **More (•••) → Search this book**. VoiceOver names the More button **Reading tools**. In **Find in Book**, enter a word or phrase, choose **This chapter** or **Whole book**, then tap **Search** on the keyboard.

Each result shows an excerpt and a chapter title. Tap a result to open that occurrence and highlight it temporarily. **Stop** keeps completed batches available. Editing the search clears previous results. A limit or skipped-section message means the list may be incomplete. Whole-book search visits prepared spine entries in order, including supported nonlinear sections.

Search captures the publication, prepared paths, opening chapter and render options. Each serial-worker task checks one cached XHTML member and calls the ordinary chapter renderer with the captured options. It restores the previous worker options and releases that render before the next task. The scanner compares Foundation strings case- and diacritic-insensitively and advances by the returned UTF-16 match range. A hit stores that range and SHA-256 of every UTF-16LE code unit in the chapter. Selection validates the bounded range and fingerprint on the staged display text before committing manual reading. Narration can continue independently. The blue match overlay clears on page changes and reflow.

## Coverage and limits

Each submission accepts 1–128 UTF-16 query units after trimming outer whitespace. It attempts at most 256 sections, admits at most 512 KiB of XHTML per section and 8 MiB total, searches rendered strings up to 256 Ki UTF-16 units, and retains up to 100 non-overlapping hits with 96-unit excerpts. Render failures and oversized sections count as skipped. Book scope also counts omitted spine items. A stopped scan or a scan that hits a limit reports partial coverage, including when exactly 100 hits were found.

The byte budget covers chapter XHTML. The existing renderer owns linked-resource limits and can allocate a rendered chapter before search checks its string length. Cancellation discards outstanding work and takes effect between renders and matches. An in-progress synchronous render or Foundation comparison can finish. Results cover characters produced by DTCoreText, including renderer substitutions. Image pixels and separate resource viewers supply no search text. Closing the sheet or choosing a hit ends the search session. The standalone RBBookSearch source-XHTML scanner remains independent.

## Validation

The native reader UI fixture exercises repeated accented text across inline markup, row limiting, cancellation and rejection of a changed rendered string. Run the existing reader UI validation with the EPUB produced by tests/make-reader-fixture.py. The portable input-budget checks run with the following command from this directory.

```sh
cc -std=c99 -Wall -Wextra -Werror tests/test-find-limits.c -o /tmp/test-find-limits && /tmp/test-find-limits
```
