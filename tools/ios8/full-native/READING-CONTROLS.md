# Native reading controls and content

For a first reading session, see the [Minstrel Text user guide](USER-GUIDE.md). The native reader renders chapter text with DTCoreText and Core Text. The controls below follow the layout introduced in [0.36](MILESTONE-0.36.md).

## Navigation

- **Contents** (bulleted list) opens publication sections. **More (•••)** opens **Reading tools**. Use **More → Search this book**, **Bookmarks**, **Notes & highlights**, **Links & media** or **Reading help**. Tools appear when the book or section supports them.
- To turn pages, swipe left or right or use the page arrows. On iPad widths, the arrows sit in the margins. The page counter applies to the current section.
- **More → Continuous reading** switches to scrolling through adjacent sections. The two arrow buttons step by overlapping screens. In **More**, choose which side holds the buttons.
- **Full screen** hides the toolbars. Use **Exit full screen** to restore them.

## Playback and independent positions

**Play** starts or resumes narration at the listening position. **Follow** on reveals that location and lets narration move the displayed text. **Follow** off returns to the manual reading location without interrupting playback. Changing Follow alone never starts narration.

Manual page turns, scrolling or choosing a section turns Follow off. To start at a particular narrated passage, touch and hold a word, then choose **Listen from here**. A single tap on ordinary text leaves playback unchanged. See [Playback controls](PLAYBACK-CONTROLS.md) for seeking, speed and sleep settings.

## Reading appearance and position

Choose **Aa** (Reading appearance) to adjust the typeface, text size, line spacing, page color, margins and display settings for this book. The face choices are Libron, Georgia, Palatino and Sans (Helvetica). Text size ranges from 16 to 36 points and line spacing from 1.0× to 1.8×. The page colors are White, Sepia and Night.

Check **Preview**, then tap **Done** to apply changes or **Cancel** to discard them. To start over, choose **Reset this book to defaults** and tap **Done**. The reader retains the text anchor through reflow and orientation changes and preserves the playback session.

## Links, footnotes, and text selection

Use **More → Links & media** to see links, footnotes, illustrations and tables in this section. Tap an illustration to enlarge it, then pinch to zoom. A web link offers **Open in Safari**.

Local XHTML IDs are indexed independently of SMIL cues and the table of contents.
Local links can therefore navigate to a fragment in another spine section. EPUB
`noteref` links and `doc-noteref` roles open the target in a native selectable note
panel, preserving the underlying reading position. Note targets may be in an
extracted XHTML file outside the spine. Missing or duplicate targets produce an
error instead of jumping to an arbitrary element.

The note panel provides readable text rather than the note's original HTML layout.
Images contribute their alternative descriptions; paragraph and list boundaries
remain readable. Internal backlink labels remain text in this panel. Note
extraction uses a 200,000-character budget; detected overflow returns a clear error
instead of presenting an incomplete note as complete.

Touch and hold a word or choose **More → Select text**. Adjust the handles on the page, then choose **Copy**, **Define** or **Highlight**. A selection that begins in verified narrated text can also offer **Listen from here**. Tap the page to clear the selection.

Opening a saved passage through **More → Notes & highlights** shows a separate selectable text panel. Where synthetic small capitals have a source string of the same UTF-16 length, the selectable string restores the source spelling. Length-changing case conversions retain the rendered spelling so that stored offsets remain valid.

Opening a saved passage, image detail, table detail or footnote turns Follow off and preserves the listening session.

## Images

Local raster images are decoded through ImageIO into bounded previews. Animated
raster images use their first frame. Image details provide the alternative
description and a native scroll view with pinch zoom. The preview dimensions are
chosen to fit the smaller reading viewport, allowing the same image to fit both
orientations without a second asynchronous chapter render.

Local SVG image files have a deliberately limited, static Core Graphics renderer:

- Paths support absolute and relative move, line, horizontal/vertical line,
  cubic/smooth cubic, quadratic/smooth quadratic, elliptical arc, and close
  commands.
- Basic shapes include rectangles, rounded rectangles, circles, ellipses, lines,
  polylines, and polygons. Groups, affine transforms, viewBox fitting, and the
  supported `preserveAspectRatio` alignments are handled natively.
- Presentation supports solid fills/strokes, opacity, fill rules, line caps,
  joins, and miter limits. CSS accepts simple tag, `.class`, and `#id` selectors,
  with specificity and source order. Compound selectors are outside this subset.
- Bounded embedded PNG/JPEG data images are supported. SVG rendering does not
  fetch external resources.

SVG text, gradients, filters, clipping paths, masks, referenced shapes, nested SVG
viewports, and general browser SVG/CSS behavior are outside this implementation.
Unsupported or invalid images receive a visible placeholder and a reason in the
resource metadata. This covers SVG files referenced by XHTML `img` elements;
inline XHTML `svg` elements are not a supported image path.

Raster input is limited to 16 MiB and SVG input to 2 MiB. A preview is at most
1,024 pixels in either dimension, usually smaller because of the viewport.
Detailed image generation stops after 24 images or after the accumulated preview
area reaches approximately two million pixels; remaining images use placeholders.
The last detailed preview may cross that area threshold by one image. SVG input
also has limits on elements, nesting, path operations, numeric values, and composed
transforms. Derived previews use a disposable content-addressed disk cache, and
the staged DTCoreText image cache has memory and entry-count targets.

## Tables and accessibility

Table details show selectable, labeled rows: each value is paired with its column
heading. Captions are retained. Merged cells are expanded by repeating their value
under the affected rows or columns, rather than recreating the publisher's visual
grid. The detail representation is limited to 500 rows, 32 columns, and 200,000
cell-text characters, and exposes a truncation flag when those table limits are
reached. Extraction overflow is checked before whitespace normalization, so a
large whitespace-heavy note cannot conceal a missing tail; oversized notes are
rejected, and affected table cells/captions are marked as truncated. The fixture
also checks ordinary note tails and table rows remain intact. Inline table rows
receive explicit block boundaries.

The reading surface exposes visible paragraphs as accessibility elements, with
meaningful labels and frames. Controls, image descriptions, selectable text, and
native detail panels have accessibility labels or native UIKit accessibility.
The text panel provides the system's native text-navigation and selection surface.
Timed paragraphs expose a Play narration from here action. The seek slider has
native adjustable accessibility actions operating in source seconds.
This does not establish full EPUB semantic accessibility, a custom heading/link
rotor on the paginated surface, or complete screen-reader conformance.

## Current validation

Use the [verification procedure](VERIFICATION.md) and [isolated validation bundle](SOURCE-PACKAGE.md#use-an-isolated-bundle-for-device-tests) for new tests. Include selection on a rendered page, opening a saved note, reflow, full screen, continuous reading, independent Follow and Play actions, and physical VoiceOver navigation.

## Historical 0.9 validation evidence

The following IDs, timing data and references to former controls such as Resume Listening describe the original 0.9 runs.

Both v9j workflows passed 35 host, 16 storage/model, and 19 controls/hit-testing
checks: engine `E2C4E7D2-F55F-438D-A5B1-F8318799E248` and player
`0DBA0F37-6747-4710-94D0-98DB21A66A25`. They cover independent position restoration,
foreground automatic following after a timed chapter boundary, and paused legacy
reading restoration with follow enabled.

The full v9j content fixture passed, run
`2AAD5591-193A-4360-9441-65337E3E3072`, with peak RSS of 29,204,480 bytes.
The checks cover font family/size and anchor retention, portrait/landscape viewport
reflow, native selection ranges,
visible-paragraph accessibility metadata, footnote text/return position,
cross-section fragments, table contents, images, and readable-content limits.
The SVG passed pixel-color and 2.5:1 aspect-ratio checks. The timed-to-untimed
transition applied the deferred reading target and stopped autoplay while retaining
Resume Listening.

The installed v9j host adds a paused reading-resume correction. Its four focused
regression checks passed on both backends. The actual ordinary database also
migrated from schema 0 to 2 without changing the saved reading anchor 1302 or
audio offset. After a real Settings-to-reader roundtrip, that anchor remained
visible while cue zero stayed paused, with Follow enabled and reading resume selected.
Live-cue/page restoration also passed after the player's 60-second and engine's
600-second background runs on v9i, both at 2×. These foreground checks remain separate
from the original successful audio measurements.
UI test launches begin with a fresh isolated database and leave ordinary reading
positions intact. Final cleanup removed the two fixture EPUBs and temporary
validation harness; the original publication and application versions were retained.
Earlier 0.8 content evidence remains in
[MILESTONE-0.8.md](MILESTONE-0.8.md), under its original build provenance.

See [MILESTONE-0.9.md](MILESTONE-0.9.md) for precise acceptance evidence, scope,
and build hashes.

The orientation test changes view bounds programmatically; it does not exercise
physical device rotation. Accessibility validation inspects the native elements
and text controls; actual VoiceOver gestures, rotor use, speech, and user testing
are separate checks. Opening a native image/selection panel does not by itself
verify every pinch, selection-handle, or clipboard interaction.

### Historical 0.9 reader fixture

These archived commands targeted the ordinary app and the 0.9 environment. For current runs, follow [Dedicated native fixtures](VERIFICATION.md#dedicated-native-fixtures) in the isolated validation bundle.

<details>
<summary>Archived 0.9 procedure</summary>

The original procedure used the `dev` host with the 0.9 build installed.
The generator creates synthetic text, images,
tables, and notes. With `--source-epub`, it also creates a small timed-to-text
companion EPUB using narration from the locally supplied book; no narration is
vendored in the repository.

```bash
cd /home/pharshid/workspace/ipad-reader-research/minstrel
NATIVE_AUDIT=/home/pharshid/tools/minstrel-ios8-build/audit/full-native/reader-0.9-validation
mkdir -p "$NATIVE_AUDIT"
python3 tools/ios8/full-native/tests/make-reader-fixture.py \
  "$NATIVE_AUDIT/Minstrel-reader-fixture.epub" \
  --source-epub '/home/pharshid/Lab-Files/Moby-Dick (Frank Muller, read-along).epub'

DEVICE_PY=/mnt/c/Users/Pharshid/AppData/Local/ipad-transfer/venv/Scripts/python.exe
"$DEVICE_PY" -m pymobiledevice3 apps push --documents local.dev.minstreltext \
  "$(wslpath -w "$NATIVE_AUDIT/Minstrel-reader-fixture.epub")" \
  /Documents/Minstrel-reader-fixture.epub
"$DEVICE_PY" -m pymobiledevice3 apps push --documents local.dev.minstreltext \
  "$(wslpath -w "$NATIVE_AUDIT/Minstrel-timed-plain-fixture.epub")" \
  /Documents/Minstrel-timed-plain-fixture.epub
"$DEVICE_PY" -m pymobiledevice3 developer dvt launch \
  'local.dev.minstreltext --verify-native-reader-ui'
```

After the reader reports the result, export the device report:

```bash
"$DEVICE_PY" \
  "$(wslpath -w "$PWD/tools/ios8/full-native/tests/export-device-report.py")" \
  --output "$(wslpath -w "$NATIVE_AUDIT")" native-reader-ui-result
```

The report is `Documents/native-reader-ui-result.plist` on the device. Check its
fresh `runID`, timestamps, `ok`, and individual assertions; an old host-side file
does not validate the current build. Export the report before removing the two
named fixture EPUBs. Keep ordinary reading databases and user publications intact.

</details>
