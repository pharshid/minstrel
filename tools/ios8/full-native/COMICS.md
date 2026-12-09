# Local CBZ reader

`RBComics` is a standalone local inventory controller. Push `[RBComics new]` from Library. It discovers up to 500 regular `.cbz` files in Downloads and the app's Documents directory. It does not call EPUB playback or reading-position APIs.

Opening a comic indexes its ZIP directory through `RBArchiveService`. Supported raster image names are sorted by a deterministic comparator that recognizes arbitrarily long digit runs. Hidden paths and macOS resource metadata are ignored. Relative archive paths determine page order; ComicInfo.xml ordering and right-to-left manga preferences are not implemented.

Only the requested page is read. The existing member reader checks declared length, CRC, and source identity. The CBZ layer permits at most 5,000 pages, 12 MiB of encoded data per page, 16,777,216 source pixels, and a 32,768-pixel maximum source dimension. ImageIO creates a thumbnail with a maximum dimension of 2,048 pixels. No pages are extracted and no image cache copies are created. JPEG, PNG, GIF, BMP, and TIFF filenames are accepted; animated or multi-image files display their first frame/image. Formats unavailable to the iOS decoder produce a visible page error.

The reader offers previous/next controls, a searchable page picker, pinch zoom and pan, and double-tap zoom. It holds the valid current image while the next requested page loads. Failed reads, invalid images, CRC errors, and changed sources leave that current page and its saved position intact. Page requests are coalesced on one serial operation queue. Cancelling a request discards its result; an in-progress bounded archive read or ImageIO decode may finish before the next request runs.

A successful display saves the page member name and index in a separate comic defaults key. The key uses the existing boot-stable file identity conversion, excluding the boot-specific device number. EPUB positions are untouched. A changed archive gets a different key. Position writes are synchronized; actual reboot persistence remains part of the device acceptance pass.

## Host verification

Run from the repository root:

```sh
cc -std=c99 -O2 -Wall -Wextra -Werror tools/ios8/full-native/RBComicPolicy.c tools/ios8/full-native/tests/test-comic-policy.c -o /tmp/minstrel-comic-policy
/tmp/minstrel-comic-policy
python3 -B tools/ios8/full-native/tests/make-comic-fixtures.py /tmp/minstrel-comic-fixtures
```

The portable suite checks numeric ordering, long numbers without integer overflow, case and leading-zero ties, hidden/unsupported names, source/encoded-image bounds, and invalid saved indices.

## Dedicated native validation

The integration hook is `void RBRunComicValidation(UIViewController *host)`, declared in `RBComicValidation.h`. Use it as an independent `--verify-native-comics` launch action after the host can present a controller. It must not be required by the existing EPUB UI suite.

Copy these generated files to the app's Documents directory before running it:

- `Minstrel-comic-pages.cbz`
- `Minstrel-comic-crc.cbz`
- `Minstrel-comic-bounds.cbz`
- `Minstrel-comic-empty.cbz`

The hook asynchronously checks ordering, filtering, decoding/downsampling, invalid page/image rejection, CRC and byte/pixel budgets, page resume, boot-stable keys, changed-source rejection, and absence of extracted pages. It then presents a temporary form-sheet navigation stack to check zoom setup, keeping the previous image and resume after an invalid page, coalescing rapid navigation, and ignoring a pending page after the reader is popped. This uses private fixture copies and an isolated defaults domain. Missing fixtures and model/UI failures produce an explicit failed report; the UI portion has a 30-second timeout.

Results are written to `Documents/native-comic-result.plist`. Compiling this code does not execute those assertions. Physical touch, rotation, VoiceOver, visual clarity, long-session memory use, and reboot resume need verification on the target iPad.
