# Native playback controls

The compact/expanded dock introduced in 0.28 is retained in the installed 0.29 reader and the isolated 0.31 candidate. The 0.30 refinement adds consistent outlines, padding and corner radii without increasing dock height. Earlier milestone records retain the labels and interaction behavior of their tested builds.

## 0.28 compact dock

At widths of 700 points and above, the default dock is one 52-point row:
Play/Pause, skip back 15 seconds, source-time slider, skip forward 30 seconds,
playback speed and More. Each button remains a 44-point target; the slider also
retains a 44-point hit area. More reveals a second 44-point row containing Sleep,
Reading place, Resume audio and Follow pages. The expanded dock is 104 points
high. The secondary row is hidden from the accessibility traversal while the
dock is compact. More exposes the accessibility label Show/Hide more playback controls and
its Expanded/Collapsed value. When a sleep timer is active, a small
indicator remains on More and its accessibility value includes the timer state.

Below 700 points, the existing 132-point three-row layout remains unchanged and
More is not shown. Expansion is transient UI state; it is not saved with book
appearance. Toggling it does not play, pause, seek, change Follow pages, or
write either reading or listening position. The reader host resizes the page
viewport and reflows around the existing visible text anchor.

The `RBValidatePlaybackControls()` assertions cover compact and
expanded geometry at 700, 768 and 1024 points, the narrow fallback at 320, 375
and 699 points, 44-point targets, non-overlap, VoiceOver element order, hidden
secondary actions, expansion callbacks and active-sleep discoverability. These
checks passed on the target device (30/30). Reader and appearance tests also verify paused and active dock reflow; physical touch and spoken VoiceOver acceptance remain pending.

The playback strip exposes Play/Pause, skip back 15 seconds, skip forward
30 seconds, playback speed, Reading place, Resume audio, Follow pages, and a
section-position slider. All times use seconds on the original narration
timeline. Changing speed does not change the slider's duration or the meaning
of a skip interval.

The 0.27 reader used two 44-point rows on iPad widths. Below 700 points,
the 0.28 dock uses three rows and retains the Reading place and Resume audio labels.
Their accessibility labels are Return to reading position and Resume listening.
Follow pages: On/Off becomes Follow: On/Off in the compact layout; its
accessibility label remains Follow pages with narration.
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
pending autoplay during extraction or fallback. Skip, seek and Resume audio
remain unavailable until loading ends; playback speed remains adjustable.

Reading place returns to the manual reading anchor and stops following
narration without pausing or seeking active audio. Resume audio returns to
the listening position, starts narration and enables following. Follow pages
controls whether narration moves the ordinary book pages; changing it does
not start or pause audio. Read-along captions disable this control while
retaining its underlying setting. The reader host owns these positions and
decides whether a listening session needs to be restored; the controls view
does not own a second audio player.

## Listen from a selected passage

An ordinary page tap does not seek, start narration or open a duplicate text
popup. It clears an existing selection when appropriate. Long press a word,
then drag the selection handles to choose text. The selection menu offers
Listen from here when the selected location maps to verified narrated text.

Text hit testing uses Core Text glyph frames and source string indices. It
does not choose the nearest paragraph from a margin touch. The explicit
Listen from here action starts at the beginning of the mapped SMIL cue; this
is not word-level alignment within a cue. If timed ranges overlap, the
narrowest containing range wins. If several cues reference the same range,
the action starts the first such cue. Untimed text, whitespace, image
attachment characters, links and offscreen points do not become narration
targets.

Native link buttons, long-press selection and page swipes retain their own
behavior, and control touches are excluded from page gestures. Selection is
bounded to the active page. Narrated accessibility paragraphs can expose a
Play narration from here custom action without making VoiceOver focus itself
start playback.

## Automated checks

`RBValidatePlaybackControls()` is an explicit device-only UIKit contract
check. It returns a result dictionary and does not change a publication or
save a reading position. It checks control geometry at 768-, 1024- and
320-point widths, accessibility labels, callback routing, drag/commit/cancel
behavior, accessibility adjustment methods, short-section bounds and cue
mapping. An independent native text-view fixture checks actual glyph hit
testing, a glyph's trailing edge, link rejection, whitespace, margins and
offscreen points.

Historical P0 diagnostic names such as `tap-text-starts-narration`,
`tapStartsSelectedCue` and `tapEnablesFollowWithoutOverwritingReading` are
retained in the reports. Those checks invoke `playFromTextIndex:` explicitly;
they do not deliver an ordinary tap or establish its current behavior. Use
the 0.25 physical interaction checks below for that acceptance.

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
| Physical rotation while playing | Repeat rotation at 0.5×, 1× and 2× with Follow pages on, then with Follow pages off. | Narration continues; the listening clock remains monotonic; Follow pages off preserves the manual reading view. |
| Rotation during interaction | Begin a seek drag or open the speed panel, then rotate. | No accidental seek, duplicate playback command, orphaned panel or misplaced touch target. |
| Headphone play/pause | Use the accessory's actual button with the app foregrounded, backgrounded and screen locked. | One press produces one expected transition; returning to the app shows the correct state and clock. |
| Headphone skip | Exercise each actual accessory gesture and identify the received command type. | Supported skip gestures move the requested source interval; unsupported track commands are not reported as passing skip tests. |
| Route removal | Disconnect wired headphones or the active Bluetooth route during narration. | Playback pauses, the source position is retained, and explicit Play resumes from that position. |
| VoiceOver transport | Navigate by swiping to every control; activate Play/Pause, both skips, speed, Reading place, Resume audio and Follow pages. | Spoken names, values and states are meaningful; each action occurs once and focus remains usable. |
| VoiceOver seek | Focus the slider and swipe up/down; test both ends and a short section. | The spoken source time changes by 15 seconds or clamps at an endpoint, and the listening position matches it. |
| VoiceOver passage action | Focus a narrated paragraph and choose Play narration from here in Actions. Repeat on an untimed paragraph and a link. | Narrated text starts the associated cue; untimed text has no false narration action; links retain their navigation behavior. |
| VoiceOver reading modes | Read elsewhere while audio continues; use Reading place, Resume audio and Follow pages. | Both anchors remain distinct and each command restores the position its label describes. |
| Selection and gestures | Single tap a narrated glyph, tap a link, swipe pages, long press text, drag the handles and choose Listen from here on a timed passage. | Ordinary taps do not seek, start narration or open a duplicate popup. Explicit Listen from here starts the selected cue; links, page turns and native text selection remain usable. |

The current remote-command layer registers play, pause, toggle, skip forward
and skip backward. Track-navigation and continuous-seek commands are separate
OS commands. Headset double/triple-click behavior must be observed for the
actual accessory rather than inferred from on-screen skip buttons.
