# Minstrel Text 0.25 — reader and interface overhaul

| Release field | Value |
| --- | --- |
| Date | 9 December 2026 |
| Target | iPad mini 1 / iPad2,6, ARMv7, iOS 8.4.1 |
| Application | Version 0.25, build 25 |
| Branch | `ios8-modernization` |
| Starting revision | `11132e4` |

**Acceptance status:** the library-corrected native code has passed fresh physical-iPad reader **97/97**, captions **26/26**, transport/geometry **26/26**, secondary UI **11/11**, appearance **29/29**, and catalog **40/40** checks. The library search-field/scope overlap is corrected, covered by a new overlap assertion, and visibly clear in the final system capture.

All **14 additional native gate cases** are complete and passing, including the AVAudioEngine and AVAudioPlayer prepared-transition and lifecycle cases. The final packages include the existing Minstrel application icons and retain the exact tested executable bytes. The **157-object reproducibility check** and **12 C plus 2 Python host suites** passed again after packaging. Final IPA identities and scoped device receipts are recorded below.

The ordinary **`local.dev.minstreltext` app is installed at 0.25 / build 25**, upgraded in place from **0.14 / build 14**. Its reading database was byte-identical immediately after installation, and stored row content was preserved through two normal launches. The original book page and dark theme reappeared in both captures. The installed branded icon was observed, and the separate validation app was removed. Source revision/export references belong to the accompanying delivery record.

## What changed

The reader now gives priority to the book, separates reading navigation from listening controls, and exposes secondary commands through a labelled More menu. Text interaction remains on the page. A normal tap no longer seeks or starts narration; the explicit **Listen from here** selection action handles that intent. A new read-along captions presentation shows only the verified current narrated fragment, using native selectable text without a competing page highlight.

The overhaul includes the library, generic reader menus, notes, search, appearance, OPDS, Storyteller sign-in and position sync, standalone audio, ABZ playlists, and comics. Shared native styles and a small set of drawn template icons replace inconsistent control presentation. Existing storage, transport, account, edition-verification, and independent-position rules remain the basis of the application.

The design rationale, primary references, Thorium investigation, palette calculations, and complete acceptance strategy are in [UI-UX-OVERHAUL-RESEARCH.md](UI-UX-OVERHAUL-RESEARCH.md). That document explicitly distinguishes primary guidance, observed implementation, and design judgment.

## Reader space and navigation

The normal reader uses a **56-point header** and **44-point page footer**. Narrated books add an **88-point transport at widths of at least 700 points**, or **132 points in the compact layout**. Plain text books hide the audio transport and captions control.

| Normal layout | Previous reserved chrome | 0.25 reserved chrome | Space returned to the page |
| --- | ---: | ---: | ---: |
| Narrated book, width at least 700 points | 312 pt | 188 pt | 124 pt |
| Plain text book, width at least 700 points | 312 pt | 100 pt | 212 pt |
| Narrated book, compact width | 356 pt | 232 pt | 124 pt |

These are calculations from the layout code at the same view size. They are not measurements of reading speed, comfort, visible word count, or physical-device performance. Text margins, type size, and the bounded line width also affect the space available to actual glyphs. Full screen hides the header and audio toolbar while retaining a visible exit in the page footer.

The header provides Library, book/chapter context, Contents, the captions control when available, Aa, and More. Contents now lists publication navigation. Search, bookmarks, notes, media, full screen, section jumps, sync, and reading help are in Reading tools. The previous permanent Select, Links & media, and section-navigation rows are removed from the visible chrome. A contextual status banner replaces the permanent diagnostic/status row.

The page-footer arrows also cross section boundaries: Previous at the first page opens the preceding section at its end; Next at the last page opens the next section. Their accessibility labels change between page and section actions. They become unavailable only where no destination exists, or during a blocked/busy reader state. Manual navigation keeps the existing separate listening position and stops page following.

Primary implementation: [main.m](main.m), [RBReaderStyle.h](RBReaderStyle.h), [RBReaderStyle.m](RBReaderStyle.m), and [RBLocalLibrary.m](RBLocalLibrary.m).

## Text interaction and the crash fix

The 0.24 Core Text fix remains in the staged dependency build. The pinned upstream checkout stays unmodified. Glyph position, advance, and string-index lookup use the copying Core Text APIs instead of dereferencing optional direct pointers that can be null on iOS 8. Empty or invalid glyph ranges remain guarded. The original crash was on the text hit-testing path; preserving this patch is necessary even though an ordinary tap no longer requests a narration seek.

A long press selects a word on the rendered page, and the two selection handles extend the selection. The menu exposes Copy, Define, Highlight, and **Listen from here** when the selected location maps to verified narrated text. Define uses the operating system's dictionary interface; actual dictionary availability remains dependent on the iPad's installed resources. Selection uses the corresponding original-spelling text, validates UTF-16/composed-character boundaries, and remains bounded by the current selectable page scope and the existing passage-size limit.

An ordinary tap clears an existing selection when appropriate. It does not open a duplicate text popup, start audio, or seek. Links retain their own control behavior, and control touches are excluded from page gestures. Narration remains available through the transport, explicit selection action, and accessible text actions.

Sources: [build.py](build.py), [RBReadingUI.h](RBReadingUI.h), [RBReadingUI.m](RBReadingUI.m), and [main.m](main.m).

## Read-along captions

### What Thorium established

The inspected lab installation is Thorium 3.5.1. Its saved Media Overlay captions preference is enabled, while TTS overlay mode and the option to use TTS highlights for Media Overlays are independently disabled. Inspection of the shipped code showed the active overlay target's text being sent through the captions event. The selected Moby Dick EPUB contains 137 SMIL files and 139 audio assets, so its EPUB format does not imply that it lacks narration.

This is evidence from saved state and installed code. No live Thorium playback screenshot was observed during this investigation. The evidence supports a focused current-fragment display; it does not establish that Media Overlay captions and the full-chapter TTS overlay are identical.

### Implemented Minstrel behavior

- The caption source is `RBTextAudit`'s verified `logicalTextByFragment` map for the listening chapter and current cue. No transcript is guessed from nearby page text.
- `RBCaptionsView` displays the complete supplied fragment in a native, read-only, selectable `UITextView`. A long fragment scrolls. A missing or unverified fragment shows an explicit unavailable state.
- The current book page and narration highlight are hidden while captions are visible. Ordinary page-follow behavior is held apart from captions. The Follow pages control is disabled for this presentation while its underlying setting is retained.
- Entering or leaving captions changes a per-book presentation preference. It does not itself seek, autoplay, or write a reading/listening position. The normal reading page is retained separately from the listening chapter.
- When the listening chapter is not the currently displayed/prepared chapter, caption text is prepared on the existing serial worker. Publication identity, generation, presentation state, and listening chapter are checked before accepting the asynchronous result. Changing publications clears caption data and invalidates outstanding work.
- Repeated updates for the same cue and text preserve selection and scroll. A new cue replaces the text. The accessibility hint advises pausing audio when selecting a passage that should remain on screen. The visible footer uses the neutral **Read-along captions** label, avoiding a stale instruction to pause when the transport already shows Play.
- Font or viewport changes force the bounded fragment's TextKit layout to complete before scroll bounds are read. Contiguous layout and clamping a non-dragging/non-decelerating view to the new content bounds prevent a reduced font from leaving the reader below the end of the text.
- The view respects day/sepia/night colors, the selected reading typeface, natural writing direction, Dynamic Type, and Bold Text. Caption timer updates do not repeatedly announce text over narration.

The displayed unit is the authored, verified overlay fragment: it may be a word, phrase, sentence, or paragraph. This release adds no synthetic word timing, transcript generation, text-to-speech engine, or DAISY parser. Standalone MP3/M4B/ABZ content without a verified text track continues to use the audio player.

Sources: [RBCaptionsView.h](RBCaptionsView.h), [RBCaptionsView.m](RBCaptionsView.m), [main.m](main.m), and the Thorium section of the research record.

## Playback and independent positions

The playback timeline sits above a grouped transport. Play/Pause and the 15-second backward / 30-second forward actions use consistently drawn template icons. Time and seeking continue to use source seconds, independently of playback speed. Loading still allows cancellation of pending playback while preventing unsupported seeking or skipping.

**Reading place** returns to the saved reading destination. **Resume audio** returns to the listening destination and starts narration. **Follow pages** shows an explicit On/Off state and remains separate from playback and captions. The Follow button has an explicit title rectangle, a centered single-line label, and explicit theme-aware normal/highlighted/disabled colors. This fixes the blank disabled label observed in the first captions screenshot while retaining its underlying setting and callback. This presentation retains the existing coordinator's independent reading and listening slots; it does not merge them into one position.

Speed settings retain presets and 0.05 adjustments between 0.5× and 2×. The small native stepper has been replaced with explicit 44-by-44-point minus/plus controls. Sleep mode and automatic rewind retain their existing policy and selection behavior, with current values visible in the controls and menu.

Sources: [RBPlaybackControls.m](RBPlaybackControls.m), [RBReadingPositionCoordinator.m](RBReadingPositionCoordinator.m), and [main.m](main.m).

## Status of all 36 audited surfaces

“Changed” means presentation or interaction code was changed in this overhaul. “Retained and integrated” means the existing behavior was reviewed and kept within the new navigation/style. These are implementation statuses; the scoped candidate results and final acceptance record below establish which checks actually ran. A passing engineering check does not establish that every interaction on its surface was physically exercised.

| # | Surface | Implementation status | Result and principal source |
| ---: | --- | --- | --- |
| 1 | Library entry and current book | Changed | Stable leading Library action, book/chapter context, one header. `main.m` |
| 2 | Contents | Changed | Chapter navigation separated from utility commands; hierarchy/current chapter retained; searchable list. `main.m`, `RBLocalLibrary.m` |
| 3 | Appearance and More | Changed | Aa remains directly available; Reading tools contains labelled secondary commands. `main.m` |
| 4 | Page surface | Changed | Smaller chrome, width-aware margins and bounded line width; remaining space goes to the page. `main.m` |
| 5 | Selection | Changed; crash fix retained | In-page handles and editing menu; explicit Listen from here; null-safe staged Core Text fix preserved. `RBReadingUI.m`, `build.py` |
| 6 | Narration gestures | Changed | Routine taps are non-seeking; long press, controls, links and page gestures keep distinct intent. `main.m` |
| 7 | Links and footnotes | Retained and integrated | Existing navigation and position behavior retained; resources are available from Reading tools and dismissible native views. `main.m`, `RBReadingUI.m` |
| 8 | Images and tables | Retained and integrated | Image zoom/description and readable table views remain; common navigation and reading appearance apply. `RBReadingUI.m` |
| 9 | Page navigation | Changed | One 44-point page footer replaces separate page/section/status rows; its arrows cross section boundaries, with destination-aware accessibility labels. Direct section choice remains in Contents/Reading tools. `main.m` |
| 10 | Full screen | Changed | Visible exit remains; the existing presentation preference is retained. `main.m` |
| 11 | Play/Pause | Changed | Primary icon control, explicit accessible state, pending-play cancellation retained. `RBPlaybackControls.m` |
| 12 | Skip backward/forward | Changed | Consistent 15/30 symbols and accessible interval labels; standalone player uses the same intervals. `RBPlaybackControls.m`, `RBAudiobooks.m` |
| 13 | Timeline | Changed presentation; behavior retained | Source-time timeline and accessible adjustment; scrubbing still commits once and supports cancellation. `RBPlaybackControls.m` |
| 14 | Rate | Changed | Presets plus 44-point fine-adjustment actions; preferred text sizes and boundary states. `RBPlaybackControls.m` |
| 15 | Sleep and resume rewind | Retained and integrated | Active values and checked menu choices retain the existing deadline/rewind policy. `main.m`, `RBPlaybackControls.m`, `RBLocalLibrary.m` |
| 16 | Resume Reading | Changed presentation; behavior retained | Reading place names its destination and preserves the listening slot. `main.m`, `RBPlaybackControls.m` |
| 17 | Resume Listening | Changed presentation; behavior retained | Resume audio states its playback intent and retains the independent reading slot. `main.m`, `RBPlaybackControls.m` |
| 18 | Follow | Changed | Follow pages keeps its explicit On/Off label visible when disabled in captions. Custom title geometry and theme colors are checked across 18 width/theme/state combinations. `RBPlaybackControls.m`, `main.m` |
| 19 | Read-along Text | Added | Verified current-fragment captions with native selection, long-text scrolling, font-reflow scroll clamping and stale-result guards. `RBCaptionsView.m`, `main.m` |
| 20 | Library rows | Changed | Title/author hierarchy, covers, separate reading/listening progress, adaptive rows and consistent sort controls. `RBLibraryController.m` |
| 21 | Library empty/loading/error states | Changed | Visible import, refresh, result-count and recovery guidance instead of a bare empty list. `RBLibraryController.m` |
| 22 | Local import and sources | Changed navigation; acquisition retained | Sources groups audiobooks, comics and catalogs; local file inventory and existing acquisition safeguards remain. `main.m`, `RBLibraryController.m` |
| 23 | Search | Changed | Clear query/result/empty states, keyboard handling and readable results; navigation intent remains protected. `RBRenderedFind.m`, `RBLocalLibrary.m` |
| 24 | Bookmarks | Retained and integrated | Add/open/delete behavior and listening-position preservation remain; shared list styling, current-item state and larger rows apply. No new custom bookmark-name model is introduced. `main.m`, `RBLocalLibrary.m` |
| 25 | Notes and highlights | Changed | Direct selection feedback, a native text note editor, 44-point edit action, unsaved-change handling and explicit deletion. `RBAnnotationUI.m` |
| 26 | Appearance settings | Changed | Current-book scope, preferred fonts, larger adjustments, preview and explicit Done/Cancel/reset behavior; anchor-preserving reflow retained. `RBReadingUI.m`, `main.m` |
| 27 | OPDS source entry | Changed | Shared tables/navigation, clearer source input and loading/empty/error states. `RBOPDSController.m` |
| 28 | OPDS acquisition | Changed presentation; behavior retained | Download/verification/recovery presentation improved; existing acquisition, cancellation and edition checks remain. `RBOPDSController.m` |
| 29 | Storyteller sign-in | Changed presentation; flow retained | Clear normal interactive device approval, native input/navigation and sign-in feedback; no token or credential export. `RBStorytellerLogin.m` |
| 30 | Storyteller position preview | Changed presentation; verification retained | Chapter and sentence context; explicit Use for reading / Use for listening actions with distinct effects. `RBStorytellerReader.m` |
| 31 | Storyteller Publish | Changed presentation; confirmation retained | Review before Save to server, clear conflict/uncertain-save guidance, fresh-check requirement retained. `RBStorytellerReader.m` |
| 32 | Standalone audiobook player | Changed | Dedicated player header, coherent transport/timeline/rate controls, chapter list and explicit foreground-listening guidance. `RBAudiobooks.m` |
| 33 | ABZ playlist | Changed | Shared styling, clearer ordered track display and native audio-player continuity. `RBABZController.m` |
| 34 | Comic browser/reader | Changed | Clear browser hierarchy, page state and visible navigation/close actions. `RBComics.m` |
| 35 | Busy and failure states | Changed | Loading feedback, dismissible contextual reader banner, understandable secondary-screen recovery text. `main.m` and secondary controllers |
| 36 | Accessibility | Changed and extended | Control names/states/hints, logical playback order, preferred fonts, native caption selection and restrained status announcements. Shared styles and relevant controllers |

The retained behavior rows are intentional: a working zoom, file inventory, storage transaction or deadline algorithm did not need rewriting merely to change its presentation. Their regression acceptance remains part of the release gate.

## Visual system and compatibility

`RBReaderStyle` provides shared colors and UIKit-drawn template icons, together with native button, navigation, table and cell styling. Interface icons are drawn at the requested size and cached. The implementation uses iOS 8 compatible APIs and does not depend on SF Symbols, modern context menus, or external interface-icon assets.

The application package also includes the six existing opaque Minstrel branding assets for iPad Home, Settings and Spotlight: `icon-small.png`, `icon-small@2x.png`, `icon-40.png`, `icon-40@2x.png`, `icon-76.png`, and `icon-76@2x.png`. This restores the bundled application icon at the required sizes without changing the accepted executable.

Ambiguous actions keep readable labels. Playback and fine-adjustment controls have explicit accessibility names; selected follow states include text and traits, rather than depending on tint alone. Primary playback control targets remain at least 44 points in the implemented width variants, and generic menu rows have a 52-point minimum. These are scoped implementation properties; native target tests and inspection must establish the actual release result. The document does not infer a whole-app accessibility certification from those values.

The research record calculates main/secondary/accent text contrast for the actual theme colors. Those opaque-text combinations exceed 4.5:1; this does not cover every publisher style, image, disabled control, system popup, or state on the device.

## Validation implemented for 0.25

The new or updated native acceptance coverage includes:

- Header/footer geometry and visible control placement, plus the compact layout.
- An ordinary text tap preserving paused time/positions and opening no popup; explicit Listen from here dispatches the selected verified passage only after successful word selection.
- Captions showing verified narration, hiding the page highlight, preserving reading/listening snapshots and playback state across mode changes, and rendering the listening chapter without replacing a different reading chapter.
- Captions Unicode fidelity, natural direction, native selection without editing, same-cue selection/scroll preservation, cue-change clearing, long fragments, theme changes, view bounds, hidden-state cleanup, unavailable/loading states, and a font-reduction fixture that must retain visible scrollable content.
- Playback targets at widths 320, 375, 699, 700, 768 and 1024, visual/accessibility order, source-time seeking, scrubbing and speed adjustment bounds. Disabled Follow text is checked for the exact On/Off title, nonzero in-bounds label geometry, visibility and nontransparent color at widths 320/768/1024 in all three themes.
- Eleven secondary-UI checks use synthetic data to exercise library target reachability, rows with independent reading/listening progress, sort callbacks, scoped search/empty-state recovery, and a visible Sources anchor, together with note-editor UTF-16 limits, failed/successful saves, draft-preserving cancellation, keyboard bounds and larger preferred fonts. The additional search-layout check inspects the visible text field and separate scope control at widths 320/540/768 in collapsed and expanded states, rejecting internal scope rows, clipping and overlap. These checks invoke native controls programmatically; they do not simulate physical gestures or access the user's books or network accounts.
- Existing selection, annotation, bookmark, appearance, acquisition and sync regressions integrated with the changed navigation.
- The isolated live Storyteller reader harness now enters sync through More at all three entry points; its account, synthetic publication and explicit-write constraints remain unchanged.

Coverage is implemented in [RBReaderUIValidation.m](RBReaderUIValidation.m), [RBCaptionsValidation.m](RBCaptionsValidation.m), [RBPlaybackControlsValidation.m](RBPlaybackControlsValidation.m), [RBSecondaryUIValidation.m](RBSecondaryUIValidation.m), the guarded note-editor validation in [RBAnnotationUI.m](RBAnnotationUI.m), [RBAppearanceValidation.m](RBAppearanceValidation.m), and [RBStorytellerLiveReaderValidation.m](RBStorytellerLiveReaderValidation.m). Compiling these checks is not equivalent to executing them.

### Findings from the physical candidate runs

The long-caption font-reduction fixture now passes on the iPad. In run `C1E485D9-7521-4A71-8D2C-0D4DA0D494B1`, content height fell from **18,287 to 10,505 points** and the bottom scroll offset moved from **17,941 to 10,159 points**, keeping the text within the new scroll bounds. That particular run still failed the separate Follow-title check; it is evidence for the caption correction, not an all-passing reader run.

The Follow correction subsequently passed all **18 exact visible-title combinations** and the complete **26 transport/geometry checks** on the physical iPad. Actual system screenshot `system-captions.png` also shows the disabled **Follow pages: On** label legibly inside its panel, without clipping or overlap.

A later explicit-Listen test failure was a fixture error: the test selected `spoken.location + 10`, the space after “short” in “This short timed section…”. Production `selectWordAtIndex:` correctly rejects whitespace. The fixture now searches for **timed** within the verified spoken range and requires successful selection of that exact word before invoking the production selection-menu action. The paused-playback and no-popup assertions remain. No production selection rule was weakened to make the fixture pass.

Actual system screenshot `system-selection.png` shows the rendered book glyphs, the selected word and both handles, the native Copy/Define/Highlight menu, wrapped highlights, and the page footer. Earlier in-app `drawViewHierarchy` captures omitted the tiled Core Text glyph layer while retaining highlights; those captures must not be treated as evidence that the physical reader displayed blank pages. Visual acceptance uses the actual system screenshots. These still images establish visible rendering and menu placement, not physical handle-drag behavior, dictionary results or VoiceOver speech.

The earlier candidate's ten passing secondary tests did not detect the library search-field/scope overlap seen in a system screenshot. The library now uses a separate scope control, and the added `librarySearchTextFieldAndScopesNeverOverlap` assertion inspects the native search text field as well as the outer frames. The final artifact passes all eleven secondary checks. The final actual system capture, `device-final/system-library.png`, confirms that the search field and scope controls no longer overlap; its SHA-256 is `cb0845a810174f793a8710c3d430d1d61f8af41360502de79bf93d05cde31250`. The visible caption footer was also made neutral (**Read-along captions**) after the old static pause instruction conflicted with a Play transport state.

## Release acceptance record

Final build directory: `/home/pharshid/workspace/minstrel-builds/ui-overhaul-v25-20261209`. Paths in the following evidence record are relative to that directory unless an absolute path is shown. Artifact metadata is in `final-artifacts.json`; the accepted reader report is `device-final/native-reader-ui-result.json`. Completed additional cases are recorded in `device-final/gates/summary.json` and their individual JSON/plist reports. `device-gates-resumed.log` records resumed launches and background/foreground process identity, ending with `ALL_GATES_PASSED 14`. The summary contains fourteen completed cases, each with `ok: true`.

| Gate | Final 0.25 artifact evidence |
| --- | --- |
| Native integration validation build | Passed: 157 source objects, version 0.25 / build 25. Existing negative-input fixture nullability warnings remain unchanged from 0.24: 74 in `RBOPDSController.m`, 9 in `RBStorytellerLogin.m`, and 11 in `RBStorytellerSync.m`. This is not a zero-warning build. |
| Final host suites | Passed again after icon packaging: all 12 C and 2 Python suites. `host-and-repro-icons.log` SHA-256: `3fdb6d88ea35457821e1e1b5308813bb25fcc743a63ddb272fdf30ba2331f6f3`. |
| Reproducible ordinary and validation artifacts | Passed again after icon packaging: 157 source objects reproduce; ordinary/validation executable bytes match each other and the binaries used for the device runs. Final IPA identities and all six bundled application icons are recorded in `final-artifacts.json`. |
| Fresh isolated native reader run on the iPad | Passed **97/97**, run `4AC94D84-7C5C-4E42-90EA-0D6212DF5DBD`, on 9 December 2026 at **23:28:52–23:29:34 Asia/Tehran** (19:58:52–19:59:34 UTC). The tested pre-icon-package signed validation IPA SHA-256 was `4c5c2a4984a2474d511ce5c0d233a9e465656ddc2d8791c48f39966aa032772c`; the final package retains its exact signed executable bytes. |
| Captions/controller acceptance on the iPad | Passed captions **26/26** and transport/geometry **26/26** in the fresh reader result, including all 18 exact Follow-title cases. System selection/captions screenshots establish visible rendering within their stated limits. |
| Secondary UI | Passed **11/11**, including the new native search-field/scope overlap assertion. Final `device-final/system-library.png` confirms the corrected layout. |
| Appearance | Passed **29/29**, run `63F45F2A-7C9D-49E3-B777-A25D3C6529FD`. |
| Catalog | Passed **40/40**, run `9B258B11-2812-47F8-A7B6-870FFC5A19AE`. |
| Comics / CBZ | Passed **21/21**, run `Minstrel.ComicValidation.2556E62C-F703-48BE-A7C9-7C890634A698`; `device-final/gates/comics.json`. |
| ABZ | Passed **13/13**, run `D1B3FACE-63E1-4347-9316-C489A0951119`; `device-final/gates/abz.json`. |
| Independent positions / P0, AVAudioEngine | Passed **35/35**, run `166241DE-ED7C-4320-B41F-029643536216`; `device-final/gates/p0-engine.json`. |
| Listening policies, AVAudioEngine | Passed **17/17**, run `30A7E941-3EBF-4530-A9A0-C46E7A0692F6`; `device-final/gates/listening-engine.json`. Background sleep-timer pause was observed before return; launch/return PID remained **1208**. |
| Playback transitions, AVAudioEngine | Passed, including **5/5 resource boundaries** and chapter handoff; run `265FDA3E-22F5-454D-8695-7A5EFDA811B1`, `device-final/gates/transitions-engine.json`. |
| Prepared transitions, AVAudioEngine | Passed, including **5/5 resource boundaries** and prepared chapter handoff; run `6B13ECE0-0057-405E-A621-5D9653BB8FCA`, `device-final/gates/prepared-engine.json`. |
| Physical tap, long press, drag, Copy and Define | Pending fresh 0.25 interaction evidence; dictionary availability must be reported honestly. |
| Rotation, full screen, VoiceOver and larger system text | Pending fresh device evidence; programmatic geometry or notification tests do not establish physical gestures/speech. |
| Background lifecycle and continuation, AVAudioEngine | Passed, run `1AB56703-B3F6-42A5-8172-41E346472973`; `device-final/gates/lifecycle-engine.json` and its background receipt. Same PID **1561** before/after background. Foreground follow displayed chapter 2, cue 6, with the page containing the cue and original audio retained. Physical remote-control and real competing-session events are outside this receipt. |
| Independent positions / P0, AVAudioPlayer | Passed **35/35**, run `A0B01A6D-CB00-42A2-984E-92932A931659`; `device-final/gates/p0-player.json`. |
| Listening policies, AVAudioPlayer | Passed **17/17**, run `8A21F049-90A1-4CE9-8302-A52192090C3E`; `device-final/gates/listening-player.json`. Real background observed; launch/return PID remained **1751**. |
| Playback transitions, AVAudioPlayer | Passed, including **5/5 resource boundaries** and chapter handoff; run `4B5B7A3C-DCDC-48AE-9C02-A47E4217AE08`, `device-final/gates/transitions-player.json`. |
| Prepared transitions, AVAudioPlayer | Passed, including **5/5 resource boundaries** and prepared chapter handoff; run `E48DF719-F4B2-493D-B0AA-350EB24CCA69`, `device-final/gates/prepared-player.json`. |
| Background lifecycle and continuation, AVAudioPlayer | Passed, run `64232F03-00F1-4ED4-9527-B1ED7E3207C8`; `device-final/gates/lifecycle-player.json`. Same PID **1910** before/after background. Foreground follow displayed chapter 2, cue 5, with the page containing the cue and original audio retained. |
| Live Storyteller reader flow against dev | Pending a fresh result for the redesigned production controls; prior server/transport acceptance is historical evidence only. |
| Ordinary-reader data preservation | Passed for the exported reading database: immediately after installation it remained byte-identical at **40,960 bytes**, schema **5**, integrity **ok**. After each normal launch, all stored rows except update-time values remained preserved; table counts stayed **3 reading positions, 0 bookmarks, 0 annotations, 0 sqlite-sequence rows**. Preferences-file export was unavailable; no complete preferences backup is claimed. |
| Ordinary `local.dev.minstreltext` upgrade | Installed **0.25 / build 25** in place over **0.14 / build 14**, using the final branded ordinary artifact. Two fresh normal launches restored the same Moby Dick chapter II page and dark theme, with ready times **3.151 s** and **2.608 s**. |
| Installed application icon | Confirmed from `SpringBoardServices.getIconPNGData`: the installed **78 × 78** icon shows the proper teal Minstrel M. `ordinary-icon-receipt.json` records its bytes and hash. |
| Validation-app cleanup | Passed: `ordinary-cleanup-summary.json` confirms the isolated validation app was removed and ordinary **0.25 / build 25** remains. |
| Source revision and delivery | The integration owner identifies the repository revision and exported source/artifact paths in the accompanying delivery record. This milestone contains no self-referential commit hash. |

The captions, transport and secondary figures identify embedded check groups and are reported separately from the reader's 97 assertions because their scopes overlap. Historical 0.24 selection acceptance, including its 85/85 reader assertions, is not a new 0.25 result. The isolated test bundle remains distinct from the ordinary reader. An uploaded or compiled IPA alone is not proof of installation, launch, or preserved user data.

### Execution scope of the additional device gates

The CBZ, ABZ, positions, listening and transition checks execute native production paths programmatically on the physical iPad. Their report assertions establish the specific state, storage, decoding and layout properties exercised. Some P0 assertion names retain historical “tap” wording; they do not override the ordinary-tap contract established by the reader check or demonstrate physical touch gestures.

Listening and lifecycle runs additionally observed a real background application state and returned to the same process. Each lifecycle case completed a chapter handoff and subsequently verified that the foreground page followed the active cue while retaining the original audio.

| Lifecycle backend | Same PID | Background interval | Source-audio advance | Difference | Foreground follow |
| --- | ---: | ---: | ---: | ---: | --- |
| AVAudioEngine | 1561 | 60.068 s | 59.882 s | −0.186 s | Chapter 2, cue 6; active cue on the visible page |
| AVAudioPlayer | 1910 | 60.003 s | 59.870 s | −0.132 s | Chapter 2, cue 5; active cue on the visible page |

Times are rounded to three decimals from the corresponding native receipts. These are two bounded, roughly one-minute background cycles, not endurance measurements.

Both lifecycle reports explicitly identify their interruption/route stimuli as synthetic notifications and their media commands as direct `RBMediaControls` handler invocation. They do not establish physical headphone or lock-screen button operation, a real competing audio session, or recovery after process termination. Transition receipts verify successful boundary progression and the reported prepared resources; no audible-gap measurement is inferred from them.

### Ordinary-app upgrade and retained data

`ordinary-preupgrade-summary.json` identifies the previous ordinary installation as **0.14 / build 14**. Its **40,960-byte** reading database had SHA-256 `a9e7c1ace40cacf203a0f3063c0aa09458d1367f71a9bfb1845d6002ee0241d7`. `ordinary-postinstall-summary.json` identifies **0.25 / build 25** and records that same byte count and hash, with schema **5** and SQLite integrity **ok**.

The first and second normal-launch summaries again report integrity **ok** and schema **5**. Their raw database hashes change after startup, while `allStoredRowsExceptUpdateTimePreserved` is true in both receipts. The comparison preserves every stored value other than the expected update-time fields; it does not claim byte-identical databases after normal use.

| Stored table | Rows before upgrade | Rows after each normal launch | Stored-content comparison |
| --- | ---: | ---: | --- |
| `reading_position` | 3 | 3 | Preserved, excluding update-time fields |
| `bookmark` | 0 | 0 | Empty table preserved |
| `annotation` | 0 | 0 | Empty table preserved |
| `sqlite_sequence` | 0 | 0 | Empty table preserved |

| Normal launch | Run identity | Started, Asia/Tehran | Fresh PID | Ready time |
| --- | --- | --- | ---: | ---: |
| First | `5715FAEE-0BED-445B-AFB4-416268522792` | 9 December 2026, 23:49:57 | 2132 | 3.151 s |
| Second | `FA59D045-D36C-4D13-A8AD-8E944D985F88` | 9 December 2026, 23:50:31 | 2146 | 2.608 s |

The underlying startup receipts use 20:19:57 and 20:20:31 UTC. Both runs used AVAudioEngine, reported an audio-cache hit and six pages, and retained their respective fresh process when foregrounded. These are two observed startup timings, not a general launch-performance guarantee. Evidence: `ordinary-first-launch-startup-summary.json`, `ordinary-second-launch-startup-summary.json`, and the corresponding native startup reports.

The first and second actual system screenshots are byte-identical, SHA-256 `967358622b62ded0ae57cb8b30deb01602cd57003c51cf218cf2a0b626fde591`. They show the same restored Moby Dick chapter II page in the dark theme. The database and screenshots establish retained state within their scopes. `ordinary-preupgrade-preferences-summary.json` records `backedUp: false` with `PyMobileDevice3Exception`; the available export covered Documents data, so a complete preferences-file backup is not claimed. Dark-theme restoration is an observed UI result.

### Final system previews and cleanup

The final branded validation package was installed before the selection/captions preview captures. `device-final/final-screenshot-receipts.json` marks these runs as `observationOnly: true`; they establish the visible presentation and do not replace the acceptance-run assertion counts.

| Preview | Run identity | Image | SHA-256 |
| --- | --- | --- | --- |
| Direct selection | `A27DA611-C7B8-4245-9CDF-BE4F666770A5` | `system-selection-final.png` | `4aa22a080c1a97dd60671c80c5ecf40caff6982313e18a98b555232d22d1b26a` |
| Read-along captions | `055499D9-AB76-4F9C-99A9-458874B52884` | `system-captions-final.png` | `df11a3e480144963d08cc8a3b0150002d4be441b3564600d327e315e56b280ce` |

The final selection image retains the visible glyphs, word selection, handles and native action menu. The final captions image includes the legible disabled Follow title and neutral **Read-along captions** footer. The installed ordinary icon was retrieved through the system's SpringBoard service and visually inspected as the proper teal Minstrel M; `ordinary-icon-receipt.json` records **4,383 bytes**, **78 × 78 pixels**, SHA-256 `4388ce80e62d38833a2e9d0914cdaafce05199099c64abeda09d4f488a4e7611`.

`ordinary-cleanup-summary.json` confirms `validationAppRemoved: true` and ordinary version **0.25**, build **25**. The ordinary reader remains installed after the isolated validation app is removed.

### Final artifact identities

All four artifacts report version **0.25**, build **25**, and contain the six existing application icon assets. Sizes below are exact bytes; hashes are SHA-256 values from the refreshed `final-artifacts.json`. Its `packagingOnlyExecutableUnchanged` and `ordinaryValidationExecutableIdentical` receipts are both true.

| Artifact path | Bundle | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| `reader/MinstrelText.ipa` | `local.dev.minstreltext` | 1,210,604 | `d29870650628c6dc16440c7c0150fd93c4edbb995f5022ea1b0016404b6316e1` |
| `reader/MinstrelText-unsigned.ipa` | `local.dev.minstreltext` | 1,196,503 | `2d0243fe4f5dd6ef43951aaea966ab4c4c75f6a0288339bda210289430e0def3` |
| `validation/MinstrelText.ipa` | `local.dev.minstreltext.validation` | 1,210,618 | `2ed96b686fae4ad02655b0f0a4b6c757a1dd48c2d436fe3a6cb0d09428059a8c` |
| `validation/MinstrelText-unsigned.ipa` | `local.dev.minstreltext.validation` | 1,196,517 | `6838e315c516d35019a5ab00fe2d60ac67317dab3cdb5a63f9f80e19f5f3601a` |

The ordinary and validation signed executables are byte-identical, SHA-256 `dc2f0b1ee4635babc01fe3a221363ddfa1901d63517698582e07df755a22823e`. Their unsigned executables are also byte-identical, SHA-256 `de6adbf2e431118d3e4cbd3ba216f190d59dabc0ba6ebeba7e360a28a0047598`. The differently identified bundles remain separate installation targets; matching executable bytes do not imply that their app data or bundle metadata are interchangeable.

## Limits retained by this release

- The target remains iOS 8.4.1 on an ARMv7 iPad. Current design guidance is applied through APIs supported by that device.
- Captions require verified synchronized text. The feature does not infer a transcript or word timings for ordinary audio files.
- Normal page selection remains the existing bounded custom selection implementation; captions use native `UITextView` selection. Physical selection-handle ergonomics and dictionary availability need device evidence.
- Standalone audio retains its existing foreground-only behavior. The interface states that requirement; the overhaul does not silently claim new background playback support.
- Storyteller still represents one shared sentence per account/book, while local reading and listening places remain independent. Published listening position has sentence granularity; the exact local audio offset remains local.
- Existing signing/Keychain availability constraints are not resolved by a visual redesign. Normal interactive account approval and the established temporary-session fallback remain the authorized behavior.
- Engineering checks can establish specific layout, state and interaction properties. They cannot establish that the interface is ergonomically perfect for every reader.
