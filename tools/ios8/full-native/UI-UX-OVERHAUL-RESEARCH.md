# Minstrel Text — UI/UX and ergonomics overhaul research

Date: 9 December 2026
Target: iPad mini 1, iOS 8.4.1, native Objective-C/UIKit reader
Status: research and design direction; not a claim that the full overhaul is implemented.

## Executive design decision

Minstrel should behave as a reading instrument first, a listening player second, and a publication-management tool third. The current reader surface exposes too many competing controls and mixes three distinct tasks: reading, listening, and managing a book. The redesign should keep the page visually dominant, make the current mode explicit, and progressively reveal secondary actions.

Preserve the important existing product strengths: independent reading/listening anchors, exact EPUB text rendering, native audio, user-controlled follow mode, persistent notes/highlights, OPDS, and Storyteller sync. Do not flatten these into a generic media player or sacrifice publication fidelity for a fashionable visual redesign.

## Research basis

### Don Norman — The Design of Everyday Things

Apply the seven-stage action model and the gulf of execution/evaluation:
- Make available actions discoverable without requiring users to guess.
- Provide clear signifiers and familiar affordances.
- Keep controls spatially and semantically mapped to the thing they affect.
- Use logical, semantic and physical constraints to prevent invalid or destructive actions.
- Make the system model understandable: reading position and listening position are separate; following is a third, explicit relationship.
- Give immediate, specific feedback for state changes and asynchronous operations.
- Make errors recoverable; avoid silent failures and ambiguous completion states.

The book's central design principles are affordances, signifiers, mapping, constraints, feedback and a coherent conceptual model. The user should never need to infer whether a button moves the reading anchor, the audio cue, or both.

### Apple Human Interface Guidelines

- Layout: hierarchy, alignment, grouping and progressive disclosure; keep the content visually dominant. <https://developer.apple.com/design/human-interface-guidelines/layout>
- Toolbars: expose only the most important actions; place secondary commands in More; keep navigation, title and actions in consistent locations. <https://developer.apple.com/design/human-interface-guidelines/toolbars>
- Menus: concise verb-led labels, group related actions, prioritize frequent actions, use icons sparingly and consistently. <https://developer.apple.com/design/human-interface-guidelines/menus>
- Typography: clear hierarchy, legibility, avoid light weights and excessive typefaces. <https://developer.apple.com/design/human-interface-guidelines/typography>
- Icons: one recognizable concept per glyph; simple, familiar, consistent stroke/weight; do not use an icon if it is ambiguous. <https://developer.apple.com/design/human-interface-guidelines/icons>
- Accessibility: generous touch targets and spacing; Apple recommends 44×44 pt default controls for iOS/iPadOS. <https://developer.apple.com/design/human-interface-guidelines/accessibility>

Compatibility constraint: this app targets iOS 8.4.1. SF Symbols and modern iOS context-menu APIs are unavailable. Use UIKit's standard bar-button system items where semantically appropriate, and a small, coherent custom glyph set only where no standard iOS 8 item exists. Do not draw fake SF Symbols or use emoji as interface icons.

### W3C accessibility and ergonomics

WCAG 2.2 target-size minimum is 24×24 CSS px with defined spacing/equivalent exceptions; for a touch-first iPad reader, use Apple's more generous 44×44 pt target as the product baseline. Avoid drag-only interactions: provide a single-tap or stepper alternative for seeking and selection adjustments. Keep focus order aligned with reading and task order. <https://www.w3.org/TR/WCAG22/> <https://www.w3.org/WAI/WCAG22/Understanding/target-size-minimum>

### Thorium Reader — observed local profile and public documentation

Lab runtime contains Thorium Reader 3.5.1 and a local user profile. The installed app was not running during inspection. The local profile contains one EPUB (Moby-Dick), not an audiobook package, so no audiobook playback screen could be observed directly.

The saved Thorium profile has these reader defaults:
- `mediaOverlaysEnableCaptionsMode = true`
- `mediaOverlaysUseTTSHighlights = false`
- `mediaOverlaysIgnoreAndUseTTS = false`
- `ttsEnableOverlayMode = false`

The open publication's reader Redux state also has captions mode enabled and Media Overlay TTS highlights disabled. This is useful evidence of the intended mode/settings, but is not proof of the actual rendered appearance because Thorium was not running.

Thorium Desktop documentation describes “Captions / clean view” as a karaoke-style mode: the current chapter text scrolls automatically, a ruler displays the current sentence, and word-level highlighting is available. The feature also applies to prerecorded audio. <https://support.thoriumreader.com/hc/en-us/articles/26763484471324-Read-Aloud-Desktop>

Thorium's audiobook listening view is deliberately different: cover, current chapter/heading, progress and playback controls, with a “show text” switch back to reading mode. The audiobook player does not invent synchronized text when the audiobook has no text track. <https://support.thoriumreader.com/hc/en-us/articles/26704637551260-Listening-Desktop> <https://support.thoriumreader.com/hc/en-us/articles/27088982057628-Listening-iOS>

Thorium's accessibility report describes synchronized text as available when the embedded audio has it, and makes visual emphasis a separate user-controllable preference. <https://www.thoriumreader.com/es/legals/desktop/accessibility-report/>

Readium's audiobook player architecture treats playback timeline, table of contents, progress, previous/next, speed, volume, media sessions and sleep timer as coordinated player concepts. <https://blog.readium.org/audiobooks-support-in-readium-web/>

### Product decision: support a text-only listening/captions mode

Support two explicit listening presentations:
1. **Player view** — cover or publication art, chapter title, timeline and transport controls. This is the correct default for audio-only audiobooks.
2. **Read-along text view** — when a verified synchronized text source exists (EPUB Media Overlays/SMIL or DAISY synchronized text), show only the currently narrated text, follow the narration, and keep transport/progress available. Do not show the full page plus a competing moving highlight.

For the read-along text view, make sentence display the default. Provide a preference for word-level emphasis, sentence-only emphasis, or no emphasis. “Text only” must not mean deleting or hiding the text; it means a clean, low-distraction text presentation with no duplicated page chrome. If no synchronized text exists, disable this mode with a plain explanation and remain in Player view. Never derive or fabricate a transcript from audio.

## Current Minstrel interface inventory and audit

The native reader currently contains:
- Library, Contents, book title, appearance (Aa), Full screen, Select, Links & media.
- Status text, page label and previous/next page controls.
- A large rendered EPUB surface with tap-to-play narration, swipe page turns, long-press selection, links, media and accessibility actions.
- Playback strip: −15, Play/Pause, +30, rate, sleep timer, Resume reading, Resume listening, Follow on/off, elapsed/total time and seek slider.
- Contents: TOC, Find, Bookmarks, Notes & Highlights, Storyteller Sync and spine entries.
- Library: catalog/list inventory, sort modes, recent progress, OPDS, audiobooks, comics and import/open flows.
- Secondary screens: appearance, playback speed, sleep timer/listening options, find, bookmarks, notes/highlights, image/table/link views, OPDS catalog/login/acquisition, Storyteller login/sync/preview/confirmation, audiobook browser and comic browser.

### Main reading surface

Problems:
- The top row has multiple text-labelled actions competing with the page; the app title consumes space without identifying the current book/section.
- “Select” is not a reading task and does not belong in the permanent primary toolbar once inline selection is available.
- “Links & media” is an implementation-oriented label rather than a user task.
- Page label, chapter navigation, status and playback all compete for vertical space on the 768×1024-class iPad mini viewport.
- The full-screen mode hides many controls, so users can lose discoverability if the exit affordance is not obvious.

Direction:
- Use a compact top bar: Back/Library, concise chapter/book context, Contents, More. Keep Aa as a contextual appearance action.
- Move Select, Links & media, audit, sync, notes and other infrequent operations into a clearly grouped More/Contents surface. Inline long-press remains the primary selection affordance.
- Reduce permanent chrome while retaining a visible, reliable way to restore it.
- Treat chapter/page context as orientation, not as a second title bar.

### Playback controls

Problems:
- The playback row currently combines transport, rate, sleep, two independent resume destinations, follow state and timeline into one dense strip.
- “Resume reading” and “Resume listening” are semantically sound but consume large space and can be mistaken for mode switches.
- Text labels are currently the only signifier for several controls; numeric skip labels are terse.
- Follow is a stateful relationship, not a playback mode, and should not visually compete with Play/Pause.

Direction:
- Primary cluster: Previous segment, Play/Pause, Next segment. On the iPad, use generous hit areas.
- Secondary cluster: −15/+30 seek, playback speed, sleep timer and More.
- Timeline: a full-width seek rail with elapsed and remaining/total time clearly associated; scrubbing must preserve source-time semantics at variable speed.
- Reading/listening positions: show a clear two-position selector or compact “Reading / Listening” destination switch, with explicit current state. Preserve their independence.
- Follow: show as a clear state indicator/toggle near the text mode, with wording such as “Follow text” and visible on/off state. Never silently change it.
- Avoid putting six or more equally weighted controls in one row on the narrow device.

### Library

Direction:
- Make book title and author the primary text. Cover is optional and must not displace metadata or progress.
- Use one consistent row/card layout, not mixed visual patterns.
- Show a compact progress indicator with explicit meaning (reading vs listening), and avoid duplicate progress percentages.
- Put sorting/filtering in one predictable control; remember the choice.
- Keep import, OPDS, Storyteller, audiobooks and comics in one “Add / Sources” flow rather than scattering entry points.
- Distinguish downloaded/local, remote catalog, and audiobook items using labels and metadata, not decorative icon clutter.

### Contents and navigation

Direction:
- Keep the chapter hierarchy, mark current chapter, and use concise descriptive labels.
- Put Find, Bookmarks, Notes & Highlights and Storyteller Sync in a secondary group.
- Keep the current chapter and current reading anchor distinct from the current listening chapter/cue.
- Avoid nested dialogs when a push navigation controller is the more predictable iOS 8 pattern.

### Appearance and reading settings

Direction:
- Separate reader typography (font, size, line spacing, margins) from display (theme, brightness, rotation, full screen) and listening preferences.
- Preview changes in context; preserve the reading anchor during reflow.
- Use a small number of high-quality font families and accessible theme contrast. Avoid redundant sliders that express nearly identical spacing effects.
- Settings should explain scope: this book, all books, or current session.

### Text selection, annotations and links

Recent 0.24 work establishes inline text selection, handles, Copy, Define and Highlight without a duplicate reader popup. Retain this direct-manipulation approach. Keep native copy/definition conventions; do not invent a custom floating palette with ambiguous icon-only actions.
- Highlight should give immediate in-page feedback and persist without forcing a modal.
- Editing notes remains a separate explicit task.
- Links must be visually distinguishable and must not trigger narration accidentally.
- Selection and narration hit-testing must remain separate gestures with predictable precedence.

### Storyteller synchronization

Direction:
- Keep manual, user-initiated Pull and Publish. Never sync silently.
- Display server/account/publication identity and edition-match status as context.
- Pull preview should show the exact remote sentence and timestamp before either anchor changes.
- Apply reading and Apply listening are separate explicit actions.
- Publish requires local sentence preview and a second confirmation.
- Keep conflict and uncertain-write states explicit; require pull before another publish.

### Audiobook and read-aloud

Direction:
- Audio-only: player view, no fake text.
- Synchronized audiobook/DAISY/SMIL: optional clean read-along text view showing only the current synchronized text. Keep a single source of truth for cue index and timeline.
- EPUB TTS: same clean view can show the current logical sentence from verified rendered text.
- Make emphasis independent from text visibility: None / Sentence / Word. Default to sentence-level or no emphasis in the clean view, not simultaneous page highlight plus text overlay.
- Text mode must preserve audio continuity, speed, skip, sleep timer, background audio, lock-screen metadata and independent reading position.
- A mode change must never autoplay, seek, or change the stored reading anchor.

## Global visual system

- Content-first, neutral chrome, consistent spacing increments (4/8/12/16/24 pt).
- Use one typographic family for interface controls; publication typography remains user-configurable.
- Use consistent icon metaphors and weight. On iOS 8, use UIKit system items where possible (Back, Done, Bookmarks, Search, Organize); custom vector glyphs only for actions with no clear standard equivalent.
- Avoid emoji icons, mixed icon styles, decorative gradients, excessive outlines, nested rounded cards and arbitrary accent colors.
- One accent color for interactive/selected state; semantic colors only for warning/error/success.
- Use a clear disabled state and explain why an action is unavailable.
- Use labels with icons when ambiguity is possible; never rely on icon-only unfamiliar controls.

## Implementation and acceptance plan

### P0 — safe reading and listening ergonomics
- Rework main toolbar hierarchy and More/Contents grouping.
- Consolidate transport layout and separate playback, seek and position destinations.
- Add clean read-along text mode for verified synchronized content; player-only fallback for audio-only sources.
- Add mode and emphasis preferences without changing stored positions or playback state.
- Ensure all primary touch targets are at least 44×44 pt on iPad mini, with sufficient separation.
- Audit landscape, portrait, full screen, small viewport, high font size and VoiceOver.

### P1 — library and navigation
- Standardize library rows, progress display, import/source entry points and metadata hierarchy.
- Simplify Contents and secondary screen navigation.
- Replace ambiguous labels and repeated status messages with concise state feedback.

### P2 — settings, iconography and accessibility
- Consolidate settings by task and scope.
- Audit every button's label, hint, value, disabled reason and focus order.
- Use standard iOS 8 icons where they exist; create a coherent custom glyph set only for gaps.
- Verify contrast, text scaling, touch target size, selection handles and keyboard/VoiceOver alternatives.

### Required acceptance
- No regression to separate reading/listening anchors or existing save/migration semantics.
- No playback interruption or autoplay on presentation changes.
- Clean read-along mode only when synchronized text is verified.
- No fake transcript for audio-only books.
- All existing host suites and reproducibility tests pass.
- Physical iPad acceptance for gestures, VoiceOver, one-handed reach, portrait/landscape, full screen, sleep, background and lock-screen playback.
- Observe at least three real users performing common tasks; Norman's framework is not a substitute for usability observation.
