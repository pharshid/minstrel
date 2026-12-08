# JavaScript-free native reader: architecture evaluation

Date: 2026-12-08. Target: iPad mini 1 (`iPad2,6`), ARMv7, iOS 8.4.1.
Base: Minstrel 3.0.1, branch `ios8-modernization`, native host at commit `955cf05`.
**Status: evaluation only.** No zero-JavaScript reader has been built, installed, or benchmarked. No existing app or book was altered.

## Decision

A fully native, zero-JavaScript **read-along engine** is technically viable and worth a bounded prototype. A fully native, zero-JavaScript **general-purpose, high-fidelity EPUB engine** would require substantial new HTML, CSS, SVG, pagination, accessibility and navigation implementations and is not justified by the current evidence. Maintain the existing working native host plus Minstrel WebKit renderer as a separate fallback during evaluation. If zero JavaScript is a product requirement, explicitly scope supported EPUB features and accept degraded or unsupported exotic publications rather than silently dropping content.

The current native app is Cordova-free but not JavaScript-free: its `native/bridge.js`, `rb.jsepub.js`, `rb.epub.reader.js`, `rb.app.js`, `rb.ui.js` and other modules remain active. Five core JS modules total 11,570 lines (reader 4,452; parser 2,895; application 2,257; UI 1,179; library 787). Other modules implement settings, storage, EPUB/CBZ/ABZ interfaces and utilities. The original book renderer dynamically mutates the DOM for media-overlay highlighting, scrolling, page layout, footnotes, TOC and fixed-layout publications.

**Important distinction:** UIKit chrome + UIWebView for content is native-hosted, not a fully native rendering engine. UIWebView/WKWebView with scripting disabled can show static XHTML but cannot provide accurate per-segment native-controlled DOM highlighting, scrolling and selection using only the ordinary iOS 8 APIs. A strict no-JS implementation therefore requires a text layout engine that owns native glyph geometry.

## Actual publication complexity

Read-only analysis of `/home/pharshid/Lab-Files/Moby-Dick (Frank Muller, read-along).epub`:

| Characteristic | Actual |
|---|---:|
| EPUB size | 1,235,991,820 bytes |
| Archive members | 434 |
| XHTML content documents | 146 |
| SMIL overlay documents | 137 |
| M4A files | 139 (1.234 GB total, largest 43.18 MB) |
| Media-overlay cue references | 10,181 |
| Cue text refs resolving to IDs in the matching XHTML | 10,181/10,181 |
| CSS files | 4 |
| SVG files | 4 |
| Tables / inline images | 2 / 4 |
| Embedded script or MathML tags | 0 / 0 |

SMIL cue categories: matched 9,928; interpolated 101; unmatched 130; audio-only 15; dropped 7. A native timeline must preserve these distinctions: audio-only and unmatched segments should not be discarded or forced onto unrelated text. Cues span 137 audio-overlay chapters, averaging 74 cues per chapter, maximum 353. Median clip duration approximately 5.44 seconds. The source is reflowable, with significant per-span IDs and some CSS styles. These properties make it a promising test fixture, **not** evidence that an arbitrary EPUB will render correctly with Text Kit.

## Proposed all-native stack (iOS 8)

- **Reader UI:** UIKit (`UIViewController`, custom `UIView`, `UIScrollView`, `UITextView` or `UICollectionView` paging), UIKit accessibility APIs, Core Animation for highlight overlays. No JavaScript engine, no UIWebView/WKWebView in this variant.
- **Document model:** Objective-C objects for publication, manifest, spine, navigation, rendition, chapters, DOM-like XML nodes, style runs, text ranges and SMIL timeline. Preserve EPUB IDs as `document-path#fragment -> NSRange` in a chapter-local model.
- **XML:** `libxml2` (`xmlReader`/DOM with external entities and networking disabled) for `container.xml`, OPF, XHTML, NCX/nav and SMIL. Handle namespaces, XML path normalization, URI fragments and media overlay units. The existing native OPF/container parsers can be reused after audit.
- **CSS & rich text:** convert supported XHTML/CSS to `NSAttributedString` with `NSParagraphStyle`, fonts, runs, attachments and link metadata. Use Text Kit 1 (`NSTextStorage`, `NSLayoutManager`, `NSTextContainer`, available from iOS 7) for standard reflowable layout, selection and accessibility. Consider Core Text `CTFramesetter` for custom page geometry and backgrounds only after benchmarks. No TextKit 2 APIs.
- **Synchronization:** native `RBOverlayTimeline` indexes time intervals per audio resource and maps text refs to native ranges. `RBPlaybackSession` owns AVFoundation playback state and native media clock. Trigger visual highlight only when cue changes; track it with a `CAShapeLayer` or `CALayer` based on glyph rectangles to avoid mutating the text on every polling tick. Respect seeks, variable rate, interruptions and clip transitions.
- **Audio:** retain tested AVAudioPlayer initially, compare AVPlayer for time observers, seeking and remote controls. Record actual cue-to-visual lag rather than assuming clock-driven highlights guarantee speed. Keep active player during memory pressure; drop inactive decoded assets.
- **Archives:** reuse `RBArchiveService` native indexed ZIP access, validated bounds, CRC and atomic writes. Prefer read-only bounded resource streams or controlled extraction; no duplicate 1.24 GB copy. Add memory/CPU/cache budgets, cancellation, and cleanup.
- **Persistence:** SQLite3 for book identity, resource locations, progress, bookmarks and settings; transaction-based migration from path-keyed Minstrel localStorage. Do not lose existing reading positions. Book data and render model stored separately.
- **Comics:** separate native `UIScrollView`/image-based reader for CBZ/ABZ. Not part of initial read-along prototype.

## Rich-text library investigation

The latest DTCoreText line (2.x) was rewritten around modern Swift and is not a drop-in iOS 8 dependency. We shallow-cloned the relevant Objective-C versions into the **external** audit directory (not vendored into the Minstrel fork):

| DTCoreText tag | Declared iOS deployment minimum in its own podspec | Finding |
|---|---|---|
| `1.6.20` | 4.3 | Potential historical reference |
| `1.6.23` | 4.3 | Potential historical reference |
| `1.6.26` | 4.3 | Potential historical reference |
| `1.6.27` (`9d2d4d2`) | 4.3 | Best candidate to prototype |
| `1.6.28` (`c0fe041`) | 11.0 | Not usable unchanged for iOS 8 |

DTCoreText 1.6.27 is BSD 2-Clause, with attribution/notice requirements and transitive DTFoundation dependencies (`~>1.7.5`). Its declared minimum alone does **not** prove it compiles with our trimmed iOS SDK/toolchain, or that its transitive dependencies resolve to iOS 8-compatible revisions. Verify/pin all dependencies and run device tests first. The library produces rich attributed strings from HTML/CSS and uses Core Text without WebView, but application-owned ID-to-range mapping, user selection, EPUB structures, media overlays and accessibility still require work.

**Do not use** Foundation's HTML-to-NSAttributedString initializer as the core EPUB engine. Apple says it is for markdown-like formatting rather than general HTML, can ignore unsupported markup, and that calling it off-main-thread risks synchronization timeouts; main-thread calls may also stall on linked resources. See Apple developer documentation.

## Feature support and fidelity gates

| Feature | Native read-along pilot | Native all-EPUB target |
|---|---|---|
| Reflowable XHTML, paragraphs, headings, lists | In scope | In scope |
| Italics, bold, paragraphs, basic CSS, fonts | In scope with bounded CSS rules | Large CSS compatibility test matrix |
| EPUB navigation/NCX, links and footnotes | In scope | Full spine/nonlinear/deep-link semantics |
| SMIL sentence/phrase-level highlighting | Primary goal | Also handle nested/par/seq, SVG references |
| Text search, selection, dictionary, accessibility | In scope | Full CJK, bidirectional and vertical-script coverage |
| Figures, tables, SVG | Limited/explicitly evaluated | Extensive renderer work |
| Fixed-layout EPUB | Out of pilot | Separate image/SVG coordinate/layout engine |
| MathML/ruby/vertical writing | Out of pilot | Separate specialized handling |
| Complex publisher CSS, floats, positioned content | Not guaranteed | High cost and visual QA burden |
| Scripted EPUBs | Unsupported by deliberate design | Unsupported if zero JS is strict |
| CBZ/ABZ | Separate UIKit image renderer | Separate UIKit image renderer |

The W3C EPUB 3.x content and reading system specifications include complex CSS, SVG, MathML and optional scripting behavior. Readium's current native iOS EPUB Navigator itself uses WKWebView with injected JavaScript, illustrating the cost of abandoning browser layout entirely. All-native does not automatically imply faster or safer for arbitrary books: XML, CSS, image and font parsers also need security hardening.

## Decision gates before deleting JavaScript

1. Implement a separate no-WebKit/no-JavaScript read-along prototype under a **new bundle identifier**, with a limited XHTML+CSS parser and deterministic `fragmentID -> NSRange` mapping. Start with chapters of the existing Moby-Dick EPUB; verify all 10,181 SMIL IDs and preserve unmatched/audio-only semantics.
2. Compare native rendering to Minstrel at matched font, margins, line height, orientation and exact book position. Capture screenshots and paragraph order, embedded images, links and table layout. Set *explicit* unsupported-feature warnings. Do not call incomplete content 'perfected'.
3. Record cold and warm: import/index time, first page, chapter switch, page turn, memory (process and total), layout time, CPU, frame drops, battery/thermal, audio continuity and cue-to-highlight delay. The current native-host + Minstrel renderer baseline is **9.33-9.46 s** to first Chapter 1 readiness in two individual runs, with roughly 60-65 MiB peak process RSS; these are not controlled averages. The zero-JS variant has **no measurements yet**.
4. Exercise repeated orientation/font changes, VoiceOver, selections, long chapters, two-column/page mode, interrupted audio, seek, background/lock-screen control and crash/restart. Run full-book cue-seek sweep, then a continuous playback endurance test. Test deliberately malformed XML, CSS, ZIP and media overlay cases.
5. Only migrate default EPUB reading after comparable fidelity, progress compatibility and measured improvements. If strict zero JS is mandatory, document the supported EPUB subset and provide a clear unsupported-book error rather than secretly switching to JS.

## Risks and rollback

**Highest risk:** EPUB layout fidelity and resource handling, not the native bridge. Secondary risks: preserving per-element IDs through attributed-string conversion, highlight redraw cost, memory churn during text layout, accessibility parity, RTL/CJK behavior, and migrating progress. A native rich-text engine can outperform the browser for simple books but may be slower or leak memory with large attributed runs, complex CSS or redraw-heavy highlights; this remains an empirical question.

Keep the original `it.readbeyond.minstrel`, current separate `local.dev.minstrelnative`, and original EPUB intact. Keep the current Cordova-free host and its WebKit renderer as fallback during development. Do not replace the proven reader or remove its source until the acceptance gates pass. No files need to be transferred to the iPad for this assessment.

## Source references

Internal:
- Minstrel EPUB/SMIL model: `cordova/src_minstrel/www/js/rb.jsepub.js` (`buildROD`, SMIL models)
- EPUB viewer and pagination: `cordova/src_minstrel/www/js/rb.epub.reader.js`
- Native publication metadata: `cordova/src_plugins/readbeyond-plugin-librarian/src/ios/{EPUBContainerParser,EPUBOPFParser}.m`
- Native archive service: `tools/ios8/native/RBArchiveService.{h,m}`
- Actual device benchmarks: `~/tools/minstrel-ios8-build/audit/native/result.json` and the audit directory
- Historical DTCoreText checkout: `~/tools/minstrel-ios8-build/audit/full-native/DTCoreText-1.6.27/DTCoreText.podspec`

Public:
- EPUB 3.3: https://www.w3.org/TR/epub-33/
- EPUB 3.3 Reading Systems: https://www.w3.org/TR/epub-rs-33/
- Apple Core Text: https://developer.apple.com/documentation/CoreText
- Apple HTML importer: https://developer.apple.com/documentation/foundation/nsattributedstring/init%28data%3Aoptions%3Adocumentattributes%3A%29
- Readium JS navigator: https://github.com/readium/swift-toolkit/blob/develop/CONTRIBUTING.md
- DTCoreText: https://github.com/Cocoanetics/DTCoreText
