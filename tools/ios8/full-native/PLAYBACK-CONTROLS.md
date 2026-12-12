# Native playback controls

For the first steps, see [Read and listen independently](USER-GUIDE.md#read-and-listen-independently).

## Simplified dock introduced in 0.36

The playback dock has no secondary drawer. Its primary controls are Play/Pause, skip back 15 seconds, the listening-position slider, skip forward 30 seconds, playback speed, Sleep, and Follow. Sleep and Follow are visible whenever the book has narration. Each button and the slider retains a 44-point minimum touch target.

At widths of 700 points and above, the complete dock is one 48-point row. At narrower widths it uses two 44-point rows (88 points total): the time/slider/Sleep row and the transport/Follow row. The narrow VoiceOver traversal follows the visible top-to-bottom order. No Reading place, Resume audio, or playback More controls are present. The separate top-toolbar More button remains the Reading tools menu for search, bookmarks, notes, and other reader actions.

Choose **Sleep** to open **Sleep timer & rewind**. Choose a countdown, which includes time spent paused, or **Sleep at end of listening section**. To cancel, tap the active timer and choose **Sleep timer: Off**. Automatic rewind applies when explicitly resuming after a pause of at least five seconds. The button title changes to the remaining minutes or `End` while a timer is active; its accessibility value describes the timer and rewind setting. Countdown, stop-at-section-end, and automatic rewind policies are unchanged.

## Independent reading and listening

The reader stores independent reading and listening anchors. Follow On reveals the saved listening position and lets subsequent narration move the displayed text; it does not start playback. Follow Off returns to the saved manual reading position; it does not pause, seek, or reset the audio clock. Manual scrolling/page navigation turns Follow off and records the new reading position.

Play/Pause remains independent. With Follow On, Play resumes the saved listening position and the text follows it. With Follow Off, Play resumes the listening position while leaving the manual reading page in place. The former Resume audio action is therefore the two explicit actions Follow On, then Play. A routine text tap remains safe and never seeks or starts narration; Listen from here remains an explicit selection/VoiceOver action.

Changing Follow never starts or pauses audio. Read-along captions may disable the Follow control while retaining its saved state. The reader host owns both positions; the controls view only sends actions and does not own another audio player.

## Transport and seeking

All times are seconds on the original narration timeline, independent of playback speed. The speed panel offers seven common speeds plus a stepper from 0.5× to 2× in 0.05× increments.

Dragging the position slider previews a new source time without issuing repeated seeks. Releasing it commits one seek. Cancellation restores the most recent playback position. Live playback updates do not move the thumb while the user is dragging. VoiceOver adjustment actions commit a 15-second seek, clamped to the section's duration. Seeking is unavailable while narration is loading. The slider always describes the listening section, which may differ from the section currently displayed for reading.

Pause remains available while narration is loading so the host can cancel pending autoplay during extraction or fallback. Skip and seek remain unavailable until loading ends; playback speed remains adjustable.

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
save a reading position. It checks control geometry at 320, 375, 699, 700, 768 and
1024 points, accessibility labels, callback routing, drag/commit/cancel
behavior, accessibility adjustment methods, short-section bounds and cue
mapping. An independent native text-view fixture checks actual glyph hit
testing, a glyph's trailing edge, link rejection, whitespace, margins and
offscreen points.

Historical P0 diagnostic names such as `tap-text-starts-narration`,
`tapStartsSelectedCue` and `tapEnablesFollowWithoutOverwritingReading` are
retained in the reports. Those checks invoke `playFromTextIndex:` explicitly;
they do not deliver an ordinary tap or establish its current behavior. Use
the physical interaction checks below on the candidate under test.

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
| Physical rotation while playing | Repeat rotation at 0.5×, 1× and 2× with Follow On, then with Follow Off. | Narration continues; the listening clock remains monotonic; Follow Off preserves the manual reading view. |
| Rotation during interaction | Begin a seek drag or open the speed panel, then rotate. | No accidental seek, duplicate playback command, orphaned panel or misplaced touch target. |
| Headphone play/pause | Use the accessory's actual button with the app foregrounded, backgrounded and screen locked. | One press produces one expected transition; returning to the app shows the correct state and clock. |
| Headphone skip | Exercise each actual accessory gesture and identify the received command type. | Supported skip gestures move the requested source interval; unsupported track commands are not reported as passing skip tests. |
| Route removal | Disconnect wired headphones or the active Bluetooth route during narration. | Playback pauses, the source position is retained, and explicit Play resumes from that position. |
| VoiceOver transport | Navigate by swiping to every control; activate Play/Pause, both skips, speed, Sleep and Follow. | Spoken names, values and states are meaningful; each action occurs once and focus remains usable. |
| VoiceOver seek | Focus the slider and swipe up/down; test both ends and a short section. | The spoken source time changes by 15 seconds or clamps at an endpoint, and the listening position matches it. |
| VoiceOver passage action | Focus a narrated paragraph and choose Play narration from here in Actions. Repeat on an untimed paragraph and a link. | Narrated text starts the associated cue; untimed text has no false narration action; links retain their navigation behavior. |
| VoiceOver reading modes | With Follow on and narration playing, turn Follow off. Navigate elsewhere. Pause, turn Follow on and check that playback stays paused. Tap Play. | Both anchors remain distinct and each command restores the position its label describes. |
| Selection and gestures | Single tap a narrated glyph, tap a link, swipe pages, long press text, drag the handles and choose Listen from here on a timed passage. | Ordinary taps do not seek, start narration or open a duplicate popup. Explicit Listen from here starts the selected cue; links, page turns and native text selection remain usable. |

The current remote-command layer registers play, pause, toggle, skip forward
and skip backward. Track-navigation and continuous-seek commands are separate
OS commands. Headset double/triple-click behavior must be observed for the
actual accessory rather than inferred from on-screen skip buttons.
