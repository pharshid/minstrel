# Minstrel Text — UI, UX and ergonomics decision record

Date: 9 December 2026

Target: iPad mini 1, ARMv7, iOS 8.4.1; native Objective-C, UIKit and Core Text.

Purpose: researched design decisions and complete surface audit for the 0.25 overhaul. Implementation, build and device acceptance are recorded separately; this document does not turn a design recommendation into a claim of completed verification.

## Design decision

The page is the primary surface. Reading, listening and publication management need different visual priority. Keep the current book and chapter identifiable; keep a reliable route to navigation and settings; give playback one coherent control group; remove permanent controls that duplicate a direct action on the page.

Preserve Minstrel's independent reading and listening positions. A presentation choice must not become an implicit seek or overwrite a position. Follow pages is the relationship between the page and narration, and must remain distinct from Play/Pause, Reading place, Resume audio and Read-along captions.

This decision record uses three kinds of evidence explicitly: primary online guidance, observations of the project and lab installation, and design judgments derived from them. “Perfect ergonomics” cannot be established from code or a checklist; the acceptance work can establish concrete interaction and geometry properties, and further observation can reveal where individual readers still struggle.

## Primary research and its application

### Norman: explain possible actions, results and recovery

Norman and Wadia's paper on touch systems identifies visible signifiers, feedback and an intelligible conceptual model as central to helping people discover actions, understand results and recover. It specifically notes accidental touches while holding electronic readers. Norman's earlier account distinguishes the signal that communicates an action from the physical possibility of performing it. [N1, N2]

Applied to Minstrel, familiar book, contents, search and playback symbols need consistent meaning. Unfamiliar concepts such as independent saved positions keep text labels. A playback button must say whether audio is playing or paused; Follow must show its state; an unavailable action must explain what is missing. Text selection uses the page and the native editing menu. The product should not ask someone to open another reader merely to copy the words already in front of them.

This is the practical application of the action cycle in The Design of Everyday Things: make the next step apparent, show that it was accepted, show its result, and provide a way to leave or recover. Removing a button is only an improvement if its task remains discoverable.

### Apple: hierarchy, grouping, icons and native interaction

Apple's layout guidance connects visual order, alignment and grouping with understanding. Its toolbar guidance says to choose the important actions deliberately and avoid crowding; additional actions can be grouped in More. [A1, A2]

For Minstrel, keep a compact top row and adjacent page context instead of stacking several rows of equally weighted commands. Put navigation with navigation, transport with transport, and per-book appearance in its own settings screen. The content receives the space saved by removing duplicate controls.

Apple's button guidance recommends a hit area of at least 44 by 44 points and visible press feedback. It also recommends text when a concise label communicates more clearly than an icon. Its icon guidance emphasizes recognizable metaphors and consistent size, detail and weight. [A3, A4]

A small icon is compatible with a large touch target. The original, coherent 24-point vector glyphs in RBReaderStyle are drawn inside larger controls; primary actions must not inherit the glyph's smaller bounds as their hit area. Native iOS 8 bar-button items remain appropriate for Done, Cancel, Add, Search and standard editing. The build targets iOS 8 using the iOS 10.3 SDK; current SF Symbols and newer menu APIs are not used. No emoji, mixed symbol fonts or copied modern system assets are needed.

Apple recommends built-in text styles and layouts that continue to work at larger accessibility sizes. Menu labels should be concise and communicate their action or current state. [A5, A6]

Use the platform interface font for controls while preserving the publication's chosen reading family. In the captions view, observe iOS 8 Dynamic Type changes explicitly, support Bold Text, preserve natural text direction and allow long content to scroll. Do not solve large type by shrinking it back down.

### W3C: measurable checks, with platform units kept distinct

WCAG 2.2's target-size minimum uses 24 by 24 CSS pixels with specified exceptions. Apple's iPad recommendation uses 44 by 44 points. These are different platform units and different criteria. Minstrel uses 44-point primary targets as its native design baseline; this is not a claim that a native app has passed a web conformance audit. [W1]

The dragging-movements criterion recommends a single-pointer alternative where dragging is otherwise required. For this reader, retain page buttons alongside swipes, skips alongside the audio slider, and native text selection and accessibility adjustment behavior. [W2]

WCAG's text-contrast reference is 4.5:1 for ordinary text and 3:1 for qualifying large text, with exceptions for inactive and incidental content. Meaningful status changes need to be available to assistive technology without unnecessary interruption. [W3, W4]

Use contrast as a measurable property of the palette. Announce an important operation's completion or failure once, but do not speak every playback-timer tick over the narration. A status message should tell the reader what happened and how to continue; render duration, cache flags and internal index terminology belong in diagnostic output.

## Thorium: what was verified and what it means

### Lab observations

Inspection of /opt/Thorium/resources/app.asar confirmed installed package version 3.5.1. The selected reader state contained:

| Setting | Saved value | Meaning of this observation |
| --- | --- | --- |
| mediaOverlaysEnableCaptionsMode | true | The Media Overlay captions preference is enabled. |
| mediaOverlaysUseTTSHighlights | false | The separate choice to use TTS highlight styling for Media Overlays is disabled. |
| mediaOverlaysIgnoreAndUseTTS | false | The saved preference does not request replacing prerecorded narration with TTS. |
| ttsEnableOverlayMode | false | The TTS overlay preference is independently disabled. |

The open publication's reader state also enabled Media Overlay captions. These are saved settings, not a playback recording or proof that a particular cue was visible. Thorium was not running during the original inspection; no live playback screenshot was observed in this investigation.

The selected local publication is an EPUB titled Moby Dick. The actual archive contains **137 SMIL files and 139 audio assets**, confirming that it is a read-along package. These counts establish resource presence, not a validation of every overlay. An EPUB can contain prerecorded narration and synchronization data; the previous report's inference “EPUB, not an audiobook package” was therefore wrong.

### Installed Media Overlay implementation

Read-only inspection of the shipped preload.js and index_reader.js inside app.asar established the mechanism for this version:

- The media-overlays configuration stores captions mode separately from TTS highlight styling.
- The active Media Overlay target supplies its textContent for captions.
- The captions branch normalizes and trims that target's text, derives presentation colors and fonts from the reading style, and sends text plus container/text styling through R2_EVENT_CAPTIONS.
- The payload requests a 120% font size; a missing valid caption clears the caption payload.
- A separate code path still applies the publication's active CSS class. Disabling TTS highlight styling is therefore not proof that all underlying publisher highlighting is disabled.

This is evidence from the installed code, not an observation of its running appearance. It supports a focused current-fragment display; it does not justify claiming that Media Overlay captions always reproduce the full-chapter TTS overlay or manufacture word-level timing.

### Official documentation

Thorium's Read Aloud documentation says that embedded prerecorded audio is used when present and operating-system speech is the alternative. It lists Captions/Clean view among the controls available for prerecorded narration. The same page describes a scrolling chapter, sentence ruler and word highlighting in its TTS discussion. These facts establish related presentation options, but do not establish that the TTS overlay and the Media Overlay captions renderer have identical layouts or timing. [T1]

Thorium's separate Desktop Listening documentation describes an audiobook view with the current heading, cover, transport controls, timeline and speed choices; it disables text search and highlighting for those audio-only books. It should not be used as evidence for a generic “Show text” control on every Desktop audiobook. [T2]

Thorium 3.5.0's official change log records independent customization of Media Overlay highlights using TTS styles and the ability to disable TTS sentence or word highlighting. That supports the distinction between captions visibility and highlight styling. It does not create word timing in a publication that has none. [T3]

### Synchronization granularity

The EPUB specification states that synchronization precision depends on the authored text fragments and overlay references. Paragraph markup limits synchronization to that paragraph; finer markup can make phrases, sentences or words addressable. [E1]

Minstrel should display the exact current verified overlay fragment. That fragment can be a sentence, a phrase, a paragraph or a word. The UI must not promise a sentence when the publisher only supplies a whole paragraph. Dividing a clip duration evenly across its words would be invented alignment and is not part of this implementation.

### Minstrel's supported presentation

**Read-along captions** presents verified EPUB Media Overlay content. The focused view shows the current narrated fragment and chapter context without an additional moving highlight or duplicate page. Playback controls remain available. Returning to the normal page preserves the independently saved reading location.

The view receives text only from the verified logicalTextByFragment map returned by RBTextAudit. The controller must bind that data to the publication, listening chapter and cue, reject stale asynchronous completions and clear stale text when changing publications. Text from a different edition, guessed text matches and inferred timings are not acceptable fallbacks.

RBCaptionsView contains no audio, synchronization, persistence or network code. It presents supplied verified text; it does not seek, play, pause or write a position. Repeated updates for the same cue and text are idempotent, preserving native selection and scroll. New cues reset to the start of their text. Users can pause narration while selecting, copying or defining words with the native UITextView editing behavior.

Long fragments scroll rather than truncate. Day, sepia and night themes, the selected publication font, Dynamic Type and Bold Text apply to the view. Text retains its original spelling and natural writing direction. An explicit loading or unavailable state replaces stale content. Narration updates do not trigger repeated VoiceOver announcements.

For standalone MP3, M4B or ABZ content without a verified text track, retain the audio player. This overhaul does not add a transcript generator, a TTS engine, a DAISY parser or synthetic word-level timings. Those would require their own content model, implementation and acceptance work; they are not prerequisites for a correct Media Overlay captions view.

## Complete surface audit and implementation contract

The following inventory covers the app's reader and secondary interfaces. “Required behavior” is a design/acceptance contract, not a statement that every row has already passed physical testing. The associated source files and release evidence determine implementation status.

| Surface | Problem or risk | Required behavior |
| --- | --- | --- |
| Library entry and current book | A long strip of commands competes with the book; destination and title are unclear. | Library is a stable leading action. Show useful book/chapter context without a second app-brand headline. |
| Contents | Navigation can become a mixed list of unrelated commands. | Preserve chapter hierarchy and current location; distinguish navigation from Find, Bookmarks, Notes and sync. |
| Appearance and More | Too many permanently visible secondary buttons. | Keep an identifiable Aa action and grouped More actions; retain labels inside the menu. |
| Page surface | Margins, chrome and fixed rows consume scarce vertical space. | Give remaining space to readable text, with bounded line width and user-selected margins. |
| Selection | A duplicate text popup breaks direct manipulation; tapping previously crashed. | Preserve the 0.24 Core Text fix and in-page selection handles; native Copy/Define/Highlight appear at the selection. |
| Narration gestures | A page turn, link or selection can be mistaken for play-from-here. | Keep gesture precedence and verified text hit-testing; empty margins and attachments are not narration targets. |
| Links and footnotes | Navigation can unexpectedly interrupt audio or strand the reader. | Preserve links as links, show the note/media in a clearly dismissible native view, preserve both saved positions. |
| Images and tables | Their source layout can be illegible on the small screen. | Retain dedicated image zoom and readable table views with descriptive labels and an obvious exit. |
| Page navigation | Separate chapter, page and status rows waste height. | Keep Previous/Next Page and concise location feedback; chapter selection belongs in Contents. |
| Full screen | Hidden controls can make the interface feel trapped. | Leave a visible exit and accessible labels; restore the same reading or listening presentation. |
| Play/Pause | Loading, paused and finished states can be confused. | One primary transport control; visible state and press feedback; preserve pending-play cancellation. |
| Skip backward/forward | Bare numbers are hard to interpret. | Familiar directional symbols with numeric intervals and explicit accessibility labels. |
| Timeline | Audio time can be confused with page progress or playback speed. | Elapsed and total/remaining time refer to source time; dragging and accessible adjustment preserve the playback contract. |
| Rate | Dense labels and a small stepper can be hard to use. | Clear current value, useful presets, fine adjustment and sufficient row/control target size. |
| Sleep and resume rewind | Configuration is buried or its active state is invisible. | A concise active-state label and explicit options; do not silently change the playback deadline. |
| Reading place | A saved text location can be overwritten by narration. | Name the destination and preserve listening position. |
| Resume audio | A book position can be mistaken for the current audio cue. | Name the listening destination and preserve independent reading state. |
| Follow pages | On/off state can be conflated with playing or showing captions. | Show its actual state; keep it separate from audio and presentation state. |
| Read-along captions | Highlighted full pages can be visually distracting. | Display only verified current narrated text; no competing highlight; missing text produces a clear state. |
| Library rows | Metadata, debug progress and sorting can overwhelm titles. | Book title and author lead; progress labels say reading or listening; sort/source entry points are consistent. |
| Library empty/loading/error states | An empty list or internal error looks broken. | Explain the state and offer the appropriate import, refresh or retry action. |
| Local import and sources | Multiple entry points obscure where content comes from. | Group local files, catalogs, audiobooks and comics in a predictable source flow. |
| Search | The query, keyboard and result status can obscure each other. | Keep the query visible, provide clear result context, distinguish no matches from failure, preserve navigation back. |
| Bookmarks | Add, select, rename and delete need different intent. | Clear labelled rows and conventional editing; opening a bookmark must not move listening accidentally. |
| Notes and highlights | Saving, editing or deleting can be hidden behind custom UI. | Immediate selection feedback, familiar note editing and explicit destructive actions. |
| Appearance settings | Scope and commit/cancel can be ambiguous. | Say that changes apply to the current book; keep preview, apply and cancel behavior coherent, preserve anchor on reflow. |
| OPDS source entry | Network addresses and errors can leak implementation terminology. | Concise input, normal navigation, understandable loading/empty/error states and safe retry. |
| OPDS acquisition | Progress can look complete before a download is usable. | Distinguish downloading, verification, ready and failure; preserve normal cancel/retry behavior. |
| Storyteller sign-in | Technical device-flow instructions can confuse the next action. | Present the normal interactive sign-in task and visible approval information; never expose tokens or diagnostic credentials. |
| Storyteller position preview | A remote timestamp alone does not identify a destination. | Show the matched publication and sentence context; Apply Reading and Apply Listening remain explicit separate actions. |
| Storyteller Publish | An uncertain write or conflict can encourage accidental overwrite. | Keep preview and confirmation, explain conflict/uncertain state, require a fresh pull when appropriate. |
| Standalone audiobook player | A separate visual language increases relearning. | Use the same transport metaphors, target sizes, state labels and time formatting. |
| ABZ playlist | Track numbers alone can be unhelpful. | Use available track titles, retain ordering and playback behavior, label controls consistently. |
| Comic browser/reader | Gesture-only navigation and ambiguous page state. | Clear item hierarchy, visible page movement and close actions, accessible page position. |
| Busy and failure states | Internal status strings can dominate normal reading. | Brief user-facing feedback; actionable recovery; diagnostics stay in reports/debug output. |
| Accessibility | Custom glyphs or frequent timers can reduce usability. | Explicit names, states and hints; logical order; no repeated narration announcements; non-color state cues. |

## Visual system and measured palette

Use one interface type family, one accent per theme, deliberate spacing, native separators where they carry hierarchy and unfilled backgrounds for ordinary reading. Group controls with space before adding borders. Avoid decorative gradients, badges with no task meaning, multiple card outlines, explanatory prose inside every button and redundant success messages.

The following values are calculated from the actual RGB definitions in RBReadingUI and RBReaderStyle using the WCAG relative-luminance formula. They compare opaque foreground colors against each theme's plain background; they do not audit photos, document CSS, disabled-state opacity or every system control.

| Theme | Main text | Secondary text | Accent text |
| --- | ---: | ---: | ---: |
| Day | 16.56:1 | 6.71:1 | 7.25:1 |
| Sepia | 15.21:1 | 6.16:1 | 6.66:1 |
| Night | 14.65:1 | 9.52:1 | 9.97:1 |

All three active text roles exceed the 4.5:1 reference in these combinations. [W3] Selected states also need a label, shape or accessibility value; the palette alone must not convey Follow, current position or availability.

## Acceptance strategy

Engineering checks must exercise observable behavior rather than only duplicating layout calculations:

1. Check 768-point portrait and 1024-point landscape layouts and the existing 320-point fallback. Primary touch areas must be at least 44 by 44 points, nonoverlapping and within bounds. Hidden legacy controls do not count as operable alternatives.
2. Exercise larger text and Bold Text, natural right-to-left passages, long chapter titles, very long narrated fragments and an empty/unavailable fragment.
3. Confirm the same cue/timer update preserves captions selection and scroll. Changing a cue changes the actual text without guessing a word position.
4. Snapshot reading/listening positions, follow mode and playback time/state around entering/exiting Read-along captions. Presentation changes must not autoplay, seek or overwrite anchors.
5. Change books and chapters while asynchronous caption work is pending. A stale completion must never display the previous publication's words.
6. Repeat physical tap, selection, handle, Copy and Define checks on the iPad; compile success alone does not establish gesture ergonomics. Dictionary availability is an operating-system resource.
7. Verify portrait/landscape, full screen, link navigation, background audio, lock-screen controls, chapter continuation, sleep and cancellation without assuming a visual redesign preserves them.
8. Re-run the existing host, native integration and reproducible-build gates. Keep test outcomes, artifact hashes and installation state in the release evidence; do not reuse historical pass counts as new results.

After engineering acceptance, observe real reading tasks: resume a book, find a chapter, copy a phrase, pause/skip audio, leave and return to one's reading place, and understand a failed download or sync. Ask readers to describe their expectation before intervening. This is a recommended usability check, not an invented requirement for three participants or a claim that the implementation is ergonomically perfect.

## Sources

Primary sources checked online on 9 December 2026. Current Apple guidance supplies interaction principles; only APIs available on the target OS are used. Short paraphrases above are separated from Minstrel-specific design judgments.

- **N1** — Don Norman and Bahar Wadia, [Opportunities and Challenges for Touch and Gesture-Based Systems](https://jnd.org/opportunities-and-challenges-for-touch-and-gesture-based-systems/), 2013.
- **N2** — Don Norman, [Signifiers, not affordances](https://jnd.org/signifiers-not-affordances/), 2008.
- **A1** — Apple, [Layout](https://developer.apple.com/design/human-interface-guidelines/layout).
- **A2** — Apple, [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars).
- **A3** — Apple, [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons).
- **A4** — Apple, [Icons](https://developer.apple.com/design/human-interface-guidelines/icons).
- **A5** — Apple, [Typography](https://developer.apple.com/design/human-interface-guidelines/typography).
- **A6** — Apple, [Menus](https://developer.apple.com/design/human-interface-guidelines/menus).
- **W1** — W3C, [Understanding Target Size (Minimum), WCAG 2.2, 2.5.8](https://www.w3.org/WAI/WCAG22/Understanding/target-size-minimum).
- **W2** — W3C, [Understanding Dragging Movements, WCAG 2.2, 2.5.7](https://www.w3.org/WAI/WCAG22/Understanding/dragging-movements).
- **W3** — W3C, [Understanding Contrast (Minimum), WCAG 2.2, 1.4.3](https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum).
- **W4** — W3C, [Understanding Status Messages, WCAG 2.2, 4.1.3](https://www.w3.org/WAI/WCAG22/Understanding/status-messages).
- **T1** — EDRLab, [Read Aloud (Desktop)](https://support.thoriumreader.com/hc/en-us/articles/26763484471324-Read-Aloud-Desktop), updated 15 May 2026.
- **T2** — EDRLab, [Listening (Desktop)](https://support.thoriumreader.com/hc/en-us/articles/26704637551260-Listening-Desktop), updated 13 May 2026.
- **T3** — EDRLab, [Thorium Desktop 3.5.0 change log](https://github.com/edrlab/thorium-reader/blob/develop/changelogs/CHANGELOG-v3.5.0.md).
- **E1** — W3C, [EPUB 3.3, section 9.3.2.3: overlay granularity](https://www.w3.org/TR/epub-33/), Recommendation 13 January 2026.

## Phase II — reclaiming the reading canvas (0.27)

The 0.26 device review showed that a full-width 44-point page footer continued to consume vertical space even when the reader already had a stable top toolbar and a separate audio dock. The second polish phase applies the same Norman principles without hiding page navigation or shrinking its touch targets:

- **Mapping:** previous/next page controls move to the left/right reading margins, adjacent to the page area they affect. Their 44 × 44 point targets remain directly operable.
- **Signifiers and feedback:** the current page count moves beside the chapter context in the header. In full-screen mode it remains visible as a compact bottom-center indicator, and the exit control uses a standard collapse icon with an explicit accessibility label.
- **Constraints:** a 48-point minimum horizontal inset protects the text column from the side controls. Layouts below 600 points retain the original footer rather than squeezing the reading column.
- **Hierarchy and efficiency:** the header decreases from 56 to 52 points while keeping 44-point toolbar targets. The wide iPad layout removes the dedicated page-footer row, recovering 48 vertical points in the measured reader viewport.
- **Consistency:** the same page-map insets are used for rendering and image sizing; the layout is validated at 320, 768 and 1024 points, in both timed and text-only reader states.

The 0.27 physical-device assertions pass for the wide side-navigation layout and the narrow footer fallback. The full-screen appearance suite also passes its entry/exit and anchor-preservation checks. These are automated geometry and behavior results, not a claim that manual touch ergonomics or VoiceOver have been certified.

## Phase III — progressive disclosure for playback (0.28)

The second canvas review found that the audio dock remained a permanent 88-point row group even when only Play/Pause, seeking and speed were needed. The 0.28 reader uses progressive disclosure rather than shrinking buttons or removing capabilities:

- **Hierarchy:** Play/Pause, skips, source-time slider, speed and More share one 52-point row on iPad widths. The time labels stay beside the slider.
- **Progressive disclosure:** Sleep, Reading place, Resume audio and Follow pages move into a second row, shown only when More is expanded. The dock grows to 104 points temporarily and returns to 52 points when collapsed.
- **Consistency:** widths below 700 points retain the proven 132-point three-row layout instead of forcing the iPad composition into a narrow viewport.
- **Accessibility:** visible controls retain 44-point targets and explicit names. Collapsed secondary controls are removed from VoiceOver traversal. More announces its state, and an active sleep timer retains a visible indicator plus an accessibility timer value.
- **State integrity:** expanding/collapsing is presentation-only. It does not alter playback, seek, Follow pages or either saved position; the reader host reflows around the same text anchor.

The 0.28 ordinary and validation binaries reproduce. On the iPad, the 30 control assertions and new paused/active reader reflow checks passed. The ordinary app was installed in place with saved positions retained. Physical touch comfort, visual inspection of both dock states and VoiceOver speech remain pending. An initial isolated AVAudioEngine listening run crashed in libAVFAudio; its retry passed, but the underlying cause remains open. See [MILESTONE-0.28.md](MILESTONE-0.28.md).
