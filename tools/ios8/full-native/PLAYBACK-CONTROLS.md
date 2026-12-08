# Native playback controls

The playback strip exposes Play/Pause, skip back 15 seconds, skip forward
30 seconds, playback speed, Resume reading, Resume listening, Follow, and a
section-position slider. All times use seconds on the original narration
timeline. Changing speed does not change the slider's duration or the meaning
of a skip interval.

On iPad widths, the strip uses two 44-point rows. At widths below 700 points,
it uses three rows and shortens the visible resume labels to Read and Listen;
their accessibility labels remain Resume reading and Resume listening.
Controls remain native UIKit views. The speed panel offers seven common
speeds plus a stepper from 0.5× to 2× in 0.05× increments.

Dragging the position slider previews a new source time without issuing
repeated seeks. Releasing it commits one seek. Cancellation restores the most
recent playback position. Live playback updates do not move the thumb while
the user is dragging. VoiceOver adjustment actions commit a 15-second seek,
clamped to the section's duration. Seeking is unavailable while narration is
loading. The slider always describes the listening section, which may differ
from the section currently displayed for reading.

Pause remains available while narration is loading so the host can cancel
pending autoplay during extraction or fallback. Skip, seek and Resume listening
remain unavailable until loading ends; playback speed remains adjustable.

Resume reading returns to the manual reading anchor and stops following
narration. Resume listening returns to the listening position and enables
follow. Follow controls whether narration moves the displayed text. The
reader host owns these positions and decides whether a listening session
needs to be restored; the controls view does not own a second audio player.

## Tap a narrated passage

Text hit testing uses Core Text glyph frames and source string indices. It
does not choose the nearest paragraph from a margin tap. A mapped passage
starts at the beginning of its SMIL cue; this is not word-level alignment
within a cue. If timed ranges overlap, the narrowest containing range wins.
If several cues reference the same range, a tap starts the first such cue.
Untimed text, whitespace, image attachment characters, links and offscreen
points do not become narration targets.

The host gives native link buttons and the existing long-press selection and
page-swipe recognizers priority over a single tap. It also checks the active
page range so that text hidden by the page mask cannot receive narration
taps. Narrated accessibility paragraphs can expose a Play narration from
here custom action without making VoiceOver focus itself start playback.

## Automated checks

`RBValidatePlaybackControls()` is an explicit device-only UIKit contract
check. It returns a result dictionary and does not change a publication or
save a reading position. It checks control geometry at 768-, 1024- and
320-point widths, accessibility labels, callback routing, drag/commit/cancel
behavior, accessibility adjustment methods, short-section bounds and cue
mapping. An independent native text-view fixture checks actual glyph hit
testing, a glyph's trailing edge, link rejection, whitespace, margins and
offscreen points.

These are programmatic view and action checks. Their result must be kept
separate from physical rotation, actual accessory events, and real VoiceOver
speech and gestures. Report each test's fresh run identifier and the exact
tested build before treating its result as current evidence.

## Physical-device acceptance checks

The following checks require direct observation on the iPad. Record pass or
fail, device/OS, build, active backend, rate, route/accessory, and any visible
or audible fault. A programmatic call to a handler does not satisfy an
accessory or VoiceOver gesture check.

| Check | Action | Required observation |
| --- | --- | --- |
| Physical rotation while paused | Rotate portrait → landscape → portrait with a visible anchor in the middle of a chapter. Repeat with large text. | The same semantic text remains on the page; controls remain reachable and unobscured. |
| Physical rotation while playing | Repeat rotation at 0.5×, 1× and 2× with Follow on, then with Follow off. | Narration continues; the listening clock remains monotonic; Follow off preserves the manual reading view. |
| Rotation during interaction | Begin a seek drag or open the speed panel, then rotate. | No accidental seek, duplicate playback command, orphaned panel or misplaced touch target. |
| Headphone play/pause | Use the accessory's actual button with the app foregrounded, backgrounded and screen locked. | One press produces one expected transition; returning to the app shows the correct state and clock. |
| Headphone skip | Exercise each actual accessory gesture and identify the received command type. | Supported skip gestures move the requested source interval; unsupported track commands are not reported as passing skip tests. |
| Route removal | Disconnect wired headphones or the active Bluetooth route during narration. | Playback pauses, the source position is retained, and explicit Play resumes from that position. |
| VoiceOver transport | Navigate by swiping to every control; activate Play/Pause, both skips, speed, resume actions and Follow. | Spoken names, values and states are meaningful; each action occurs once and focus remains usable. |
| VoiceOver seek | Focus the slider and swipe up/down; test both ends and a short section. | The spoken source time changes by 15 seconds or clamps at an endpoint, and the listening position matches it. |
| VoiceOver passage action | Focus a narrated paragraph and choose Play narration from here in Actions. Repeat on an untimed paragraph and a link. | Narrated text starts the associated cue; untimed text has no false narration action; links retain their navigation behavior. |
| VoiceOver reading modes | Read elsewhere while audio continues; use Resume reading, Resume listening and Follow. | Both anchors remain distinct and each command restores the position its label describes. |
| Selection and gestures | Single tap a narrated glyph, tap a link, swipe pages, and long-press text. | Tap-to-play does not intercept link activation, page turns or native text selection. |

The current remote-command layer registers play, pause, toggle, skip forward
and skip backward. Track-navigation and continuous-seek commands are separate
OS commands. Headset double/triple-click behavior must be observed for the
actual accessory rather than inferred from on-screen skip buttons.
