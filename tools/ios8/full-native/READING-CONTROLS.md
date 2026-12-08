# Native reading controls and content — 0.8

Minstrel Text now provides native reading appearance controls, local links and
footnotes, image details, readable table details, and a selectable text panel.
The chapter remains a DTCoreText/Core Text document; these features introduce no
JavaScript or WebView.

### Reading appearance and position

The appearance panel offers Georgia, Palatino, and Helvetica, a 16–36 point base
text size, line-height multiples from 1.0 to 1.8, and white, sepia, or night page
colors. Relative heading sizes and bold/italic traits are retained. The renderer
applies the selected family and spacing even when publisher CSS specifies them.
Appearance changes rerender on the publication worker and restore the visible
UTF-16 text anchor. Pagination also restores that anchor when the viewport changes
between portrait and landscape dimensions.

The controls retain the reader's appearance preferences. Prepared chapters use
the same presentation settings so that chapter navigation does not revert to an
earlier font choice. Appearance changes preserve the playback session rather than
opening the audio again.

### Links, footnotes, and text selection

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

The Text action, or a touch-and-hold on a passage, opens the section in a native
`UITextView` for selection and copying. The panel retains the source text position.
Where synthetic small capitals have a source string of the same UTF-16 length,
the selectable string restores the source spelling. Length-changing case
conversions retain the rendered spelling so that stored offsets remain valid.
Selection handles belong to the native text panel; they are not drawn directly
over the paginated Core Text surface.

### Images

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

### Tables and accessibility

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
This does not establish full EPUB semantic accessibility, a custom heading/link
rotor on the paginated surface, or complete screen-reader conformance.

### Verified on the iPad

The reader fixture passed the on-device checks for font family and size, position
retention after typography changes, portrait/landscape viewport reflow, native
selection ranges, visible-paragraph accessibility metadata, footnote text and
return position, cross-section fragment navigation, readable table contents, and
image detail presentation. The fixture's SVG passed pixel-color checks and its
2.5:1 aspect-ratio check. The natural transition from its timed section to its
text-only section also passed.

The orientation test changes view bounds programmatically; it does not exercise
physical device rotation. Accessibility validation inspects the native elements
and text controls; actual VoiceOver gestures, rotor use, speech, and user testing
are separate checks. Opening a native image/selection panel does not by itself
verify every pinch, selection-handle, or clipboard interaction.

### Reproduce the reader fixture

Run these commands from the repository on the existing `dev` host after installing
the current Minstrel Text build. The generator creates synthetic text, images,
tables, and notes. With `--source-epub`, it also creates a small timed-to-text
companion EPUB using narration from the locally supplied book; no narration is
vendored in the repository.

```bash
cd /home/pharshid/workspace/ipad-reader-research/minstrel
NATIVE_AUDIT=/home/pharshid/tools/minstrel-ios8-build/audit/full-native/reader-0.8-validation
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
