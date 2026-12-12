# Find in Book

In an open EPUB, tap **More (•••) → Search this book**. VoiceOver names the More button **Reading tools**. In **Find in Book**, enter a word or phrase, choose **This chapter** or **Whole book**, then tap **Search** on the keyboard.

Each result shows an excerpt and a chapter title. Tap a result to open that occurrence and highlight it temporarily. **Stop** keeps the matches already displayed and pauses before the unfinished section. **More results** replaces the displayed page with the next batch. It resumes at the first unexamined text offset, including in the middle of a chapter. Editing the search clears previous results. Whole-book search visits prepared spine entries in order, including supported nonlinear sections.

## Searching while reading online

**Whole book** can search sections you have yet to open. Minstrel checks the EPUB directory and reads each eligible chapter from its verified cache, from a matching offline copy saved during this session, or from the server. It fetches one missing XHTML chapter at a time on a separate queue. The search uses placeholders for illustrations and never requests artwork or narration. The reader can continue preparing nearby sections and playing audio independently.

If a chapter fails to load, Minstrel lists it under **Unavailable** and continues the batch with cached sections and any verified offline copy. A new batch can try the network again. To retry skipped sections, check the connection and tap **Search** again. The progress line shows how many sections were searched and how many were unavailable.

## Matching and navigation

Search captures the publication, prepared paths, opening chapter and render options. The reader's serial worker renders one chapter at a time, restores the previous options and releases the render before the next task. The scanner compares Foundation strings case- and diacritic-insensitively and advances by the returned UTF-16 match range. A hit stores that range and SHA-256 of every UTF-16LE code unit in the chapter. Selection validates the bounded range and fingerprint on the staged display text before committing manual reading. Narration can continue independently. The blue match overlay clears on page changes and reflow.

## Coverage and limits

Each submission accepts 1–128 UTF-16 query units after trimming outer whitespace. One batch attempts up to 256 sections, admits up to 8 MiB of XHTML and retains up to 100 non-overlapping matches with 96-unit excerpts. Choose **More results** when a batch ends before the book does. Section progress and match counts are cumulative across batches.

The renderer admits at most 512 KiB of XHTML per search section. Missing, larger or unrenderable sections appear under **Unavailable**. Book scope also reports the number of omitted spine items. Rendered chapters are searched in 16,384-unit windows even beyond the former 256 Ki-unit text cutoff. Each window includes trailing whole characters to catch phrases spanning its boundary. Only matches starting in the window’s core are accepted, and the next match must start after the previous range.

For online books Minstrel checks both the expanded XHTML length and ZIP record length before fetching a section. Each record can use up to 640 KiB including compression and header overhead. The larger of those two lengths counts against the 8 MiB batch limit, even for cached chapters. This bounds the source material searched in a batch. Network retries and unrelated reading requests can add traffic.

**Stop** discards unfinished results immediately. A single section request, including its bounded retries, a synchronous render or a Foundation comparison may finish. A new search can use cached chapters while that request is still in flight. Results cover characters produced by DTCoreText, including renderer substitutions. Image pixels and separate resource viewers supply no search text. Closing the sheet or choosing a hit ends the search session. The standalone RBBookSearch source-XHTML scanner remains independent.

## Validation

The native reader UI fixture exercises repeated accented text across inline markup, row limiting, cancellation and rejection of a changed rendered string. Its in-memory remote EPUB fixture also looks up an uncached phrase in an illustrated chapter, checks the hit against the normal page text, verifies a single range fetch without artwork or narration and checks reuse after an interruption. Run the existing reader UI validation with the EPUB produced by tests/make-reader-fixture.py. The portable input-budget checks run with the following command from this directory.

```sh
cc -std=c99 -Wall -Wextra -Werror tests/test-find-limits.c -o /tmp/test-find-limits && /tmp/test-find-limits
```
