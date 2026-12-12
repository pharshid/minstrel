# Native audio metadata and source anchors

## Audio library

`RBAudiobooks` lists local filenames immediately. A serial worker indexes MP3 and M4B metadata, prioritizes visible rows and discards results from earlier refreshes. ABZ keeps its existing archive workflow. Refresh after replacing a file. The shared in-memory cache keys each path by device, inode, length and modification and change timestamps. The player retains AVFoundation chapter timing and uses the same metadata helper for missing titles and artists.

`RBID3Metadata` prefers AVFoundation common metadata. The MP3 fallback reads ID3v2.3 and v2.4 title, artist, album, album artist, genre, track, disc and embedded pictures. Text may be Latin-1, UTF-8 or UTF-16. The decoder accepts at most 4 MiB per tag and 1,024 frames. It skips compressed and encrypted frames. Missing, unsupported or malformed tags can leave only the filename. The fallback does not parse ID3v1, ID3v2.2, linked artwork or chapter frames.

Artwork must be a single JPEG or PNG of at most 2 MiB, 4,096 pixels on either axis and 8,388,608 pixels total. The shared thumbnailer emits at most 48 KiB. No full-size image is retained in the audio index. These bounds cover the app's parser and artwork handling. AVFoundation manages its own metadata reads.

## Portable text locations

`RBPortableLocations` can add a version 1 `reading.source` object to the existing rendered anchor. The publication worker reads the corresponding XHTML from its leased cache. It verifies the complete text of the innermost matching ID or, without an ID, the body. The comparison normalizes whitespace and canonical Unicode forms, accounts for inline images and reverses verified small-caps transformations.

`sourceNode` lists zero-based child indices starting at the XML document element and counting all children, including comments and whitespace. `sourceOffset` counts UTF-16 units from the start of the addressed XML text or CDATA node. The address is walked again before export. The object also includes chapter, fragment, rendered offset and bounded prefix, quote and suffix from that node. This address applies to the same parsed edition. It is not an EPUB CFI.

The enrichment is optional. Ambiguous IDs, changed text, offsets within an expanded glyph, whitespace or an attachment, and unsafe or oversized inputs preserve the rendered anchor alone. The helper limits source files to 1 MiB, rendered and source text to 524,288 UTF-16 units each, and source traversal to 50,000 nodes with a depth limit of 128. It does not infer a new position by finding a quotation elsewhere.

## Checks

From this directory, run `python3 -B tests/run-host.py` for the integrated host suite. To isolate the ID3 decoder, run the following in a disposable build directory with paths adjusted as needed.

```sh
out=$(mktemp -d)
cc -std=c99 -Wall -Wextra -Werror -fsanitize=address,undefined \
    tests/test-id3.c RBID3.c -o "$out/test-id3" && "$out/test-id3"
```

The device reliability checks call `RBID3Validation()` with synthetic local tags and `RBSourceAnchorValidation()` with in-memory XHTML fixtures. Inspect the individual checks for Unicode, replacement, artwork, malformed tags, nested and duplicate IDs, whitespace, attachments, canonical equivalence and small caps. Host parser tests alone cannot verify iOS metadata extraction, artwork decoding or native text mapping.
