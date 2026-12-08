# Native reading controls and content — 0.9

Minstrel Text now provides native reading appearance controls, local links and
footnotes, image details, readable table details, and a selectable text panel.
The chapter remains a DTCoreText/Core Text document; these features introduce no
JavaScript or WebView.

### Playback and independent positions

The footer provides play/pause, back 15 seconds, forward 30 seconds, a seek
slider, playback speed, Resume Reading, Resume Listening, and Follow. Speed is
global and ranges from 0.5× to 2× with pitch preservation. Displayed times,
skips, seeks, and saved offsets always use the original narration timeline.
Dragging the slider previews a position; release commits it once, while cancel
returns the display to the current audio clock.

A tap on narrated text starts its corresponding SMIL cue and enables Follow.
Untimed text, margins, whitespace, and native links do not start playback.
Page turns, section changes, and local-fragment navigation turn Follow off and
update the independent reading anchor; they leave the listening session intact.
The displayed chapter and listening chapter can therefore differ, including
reading an untimed section while audio from a timed section continues.
Automatic following waits for audio readiness before changing the chapter view.
During background listening it defers chapter layout; on return, Follow reveals
the latest listening chapter and cue.
Large unprepared section jumps can take several seconds to load, particularly
with the AVAudioPlayer compatibility backend.

Resume Reading restores the manual reading anchor without seeking or pausing
audio. Resume Listening reveals and resumes the saved listening cue and enables
Follow. Enabling Follow reveals the current cue without itself seeking. Both
positions, their separate chapters, Follow state, and resume mode persist across
reopening; existing SQLite positions migrate without losing their offsets.
An existing reading-resume position stays visible while restored audio is paused,
even when Follow is enabled for later playback. Initial cue publication and
foreground restoration do not replace that page. Explicit Follow or Resume
Listening reveals the cue; ordinary Play also follows when Follow is enabled.

A natural transition from narration into an untimed linear section stops
autoplay and enters reading mode there. Resume Listening remains available from
the retained audio anchor even though the displayed section has no narration.
See [MILESTONE-0.9.md](MILESTONE-0.9.md) for backend and validation details.

### Reading appearance and position

The appearance panel offers Georgia, Palatino, and Helvetica, a 16–36 point base
text size, line-height multiples from 1.0 to 1.8, and white, sepia, or night page
colors. Relative heading sizes and bold/italic traits are retained. The renderer
applies the selected family and spacing even when publisher CSS specifies them.
Appearance changes rerender on the publication worker and restore the visible
UTF-16 text anchor. Pagination also restores that anchor when the viewport changes
between portrait and landscape dimensions.

The controls retain the reader's global appearance preferences. Prepared chapters use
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

Text selection, image details, table details, and footnote panels turn Follow off
and retain the underlying reading location. Opening those panels leaves narration
playing or paused as it was. Typography and speed panels also preserve the audio
session; opening them does not independently switch the reading mode.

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
Timed paragraphs expose a Play narration from here action. The seek slider has
native adjustable accessibility actions operating in source seconds.
This does not establish full EPUB semantic accessibility, a custom heading/link
rotor on the paginated surface, or complete screen-reader conformance.

### Validation evidence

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

### Reproduce the reader fixture

Run these commands from the repository on the existing `dev` host after installing
the current Minstrel Text build. The generator creates synthetic text, images,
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
