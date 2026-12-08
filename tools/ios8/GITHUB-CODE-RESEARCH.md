# GitHub source research for native, zero-JavaScript Minstrel

Date: 2026-12-08. Target: iPad mini 1, ARMv7, iOS 8.4.1.
Project: Minstrel fork, branch ios8-modernization.
Status: source research only. No replacement app has been built or deployed.

## Shortlist

| Rank | Project / revision | License | Best source to reuse | Compatibility |
|---|---|---|---|---|
| 1 | Cocoanetics/DTCoreText tag 1.6.27, 9d2d4d2 | BSD-2-Clause | Core/Source/DTHTMLAttributedStringBuilder.m, DTCoreTextLayouter.m, DTCoreTextLayoutFrame.m, DTCSSStylesheet.m, DTAttributedTextView.m | Podspec minimum iOS 4.3. Best direct-build candidate, not yet tested on ARMv7; requires compatible DTFoundation submodules. |
| 2 | readium/swift-toolkit, 4a52c7f | BSD-3-Clause | Sources/Streamer/Parser/EPUB/SMIL/SMILParser.swift, Tests/StreamerTests/Fixtures/SMIL | Port XML parsing semantics to Objective-C/libxml2; modern toolkit cannot be built unchanged for iOS 8. |
| 3 | kad-air/sheafs, 2f90d64 | MIT | Packages/SheafsKit/Sources/SheafsKit/Text/ChapterBuilder.swift, ChapterPositions.swift, XHTMLConverter.swift, XPointer.swift; Sheafs/Reader/Paginator.swift | Strong anchor-ID and UTF-16 position mapping model, with tests. Current SwiftUI/iOS 27 app cannot be linked unchanged. |
| 4 | hongfei0721/XMReader, e59898a | MIT, with third-party notices | XMReader/Classes/Parsers/XMEPUBParser.m, Rendering/XMTextLayout.m, XMTextPageViewController.m, Internal/XMReadingProgressStore.m | Objective-C code may be selectively ported; current podspec requires iOS 14 and DTCoreText 1.6.28, which itself requires iOS 11. |
| 5 | CHANG-JUI-LIN/Yuedu-reader, 2b8cc95 | MPL-2.0 | Modules/Core/ReaderCore/CoreText/CoreTextPaginator.swift, EPUBAttributedStringBuilder.swift, ReaderPlaybackHighlight.swift, FragmentGeometryStore.swift; Modules/Features/Reader/EPUBMediaOverlayPlaybackCoordinator.swift | Architecture and UX reference, not a direct import: Swift/Combine/async code, file-level MPL obligations. Some complex content still uses WKWebView or JavaScriptCore, so the entire project is not JavaScript-free. |
| 6 | readium/go-toolkit, 531b884 | BSD-3-Clause | pkg/parser/epub/parser_smil.go, parser_smil_test.go, parser_smil_performance_test.go, media_overlay_service.go | Namespace-aware nested SMIL parsing and current performance techniques; port algorithms to Objective-C, not Go runtime. |
| Test | w3c/epub-tests | Check individual test rights | tests/mol-timing-synchronization_multiple_audio, mol-audio-no-clipbegin, mol-audio-no-clipend, mol-navigation, mol-timing-synchronization_svg | Official EPUB reading-system test cases; use for regression and interoperability. |
| Test | w3c/epubcheck | BSD-3-Clause | src/test/resources/epub3/09-media-overlays/files; SmilClock.java | Run externally on dev for conformance and test clock parsing; no Java runtime on iPad. |
| Lower | FolioReader/FolioReaderKit | BSD-3-Clause | Historical EPUB media overlays UI | Archived, iOS 9, WebKit/JavaScript dependency; not a zero-JS core. |
| Avoid as core | koreader/crengine | GPL-2.0 or later | C++ HTML/CSS and pagination engine | Heavy integration and license obligations, disproportionate for iOS 8. |
| Avoid copying | stradichenko/audiobook.koplugin | AGPL-3.0 | epubmediaoverlay.lua | Interesting audiobook behavior but AGPL and Lua runtime conflict with the preferred standalone native architecture. |

## Important source-level findings

### Direct layout candidate: DTCoreText 1.6.27

- DTCoreText generates NSAttributedString from HTML/CSS and lays out text through Core Text without WebKit.
- Pin 1.6.27, not 1.6.28: the latter's own CocoaPods spec declares iOS 11.0.
- The 1.6.27 spec depends on DTFoundation/Core, DTFoundation/UIKit, DTFoundation/DTHTMLParser and DTFoundation/DTAnimatedGIF near 1.7.5. Pin and test all dependencies before claiming deployability.
- DTCoreText anchors do not automatically guarantee that every EPUB XHTML span ID is retained as a precise attributed-string range. Our native parser must construct a definitive chapter-path-plus-fragment-ID to NSRange index.
- Compare DTCoreText frames against Text Kit 1 (available on iOS 7+) for memory, pagination, links, selection and accessibility on actual hardware.

### Anchor and progress mapping: Sheafs

- ChapterBuilder records element IDs and UTF-16 offsets while converting XHTML into blocks and style runs.
- ChapterPositions keeps positions stable through content changes using element paths and text offsets.
- XPointer provides a useful position representation independent of page number, useful when font or orientation changes.
- Port ideas, not modern SwiftUI/SwiftData dependencies. Reproduce the upstream tests with Objective-C fixtures.

### SMIL parser: Readium

- Swift SMILParser uses a namespace-aware XML document; supports nested seq/par, text/audio/video/image references and SMIL clocks. Fixtures cover basic, nested, missing text, empty seq, audio clip times and seq textref.
- Go parser traverses XML nodes and resolves URLs; separate tests and performance cases cover SMIL behavior. Its 2026 changelog describes fewer XML allocations and faster EPUB package parsing.
- The Swift toolkit currently documents media-overlay playback as planned; its parsing code alone is not a complete audiobook player.
- Implement an Objective-C RBOverlayParser using system libxml2; compare its normalized output against Minstrel's existing JS parser before deleting JS. Preserve audio-only, unmatched, interpolated and dropped segment semantics.
- Do not use Yuedu's EPUBMediaOverlay.swift as a parser: its SMIL handling uses regex rather than proper namespace-aware XML.
- Yuedu's AVPlayer playback coordinator uses 150 ms periodic time observation, but the inspected implementation tracks the first audio resource only. It needs multi-resource/chapter handoff and interruption recovery for Moby-Dick.

### Objective-C reuse: XMReader

- Its XMEPUBParser implements package/manifest/navigation parsing and resource limits using Objective-C. It currently extracts EPUBs to a working directory; do not copy this behavior because we already have a bounded, working archive service and want no second 1.24 GB copy.
- XMTextLayout and XMTextPageViewController show how to render native DTCoreText page frames.
- XMReadingProgressStore demonstrates UTF-16 offset-based progress restoration.
- Current 2026 library targets iOS 14, references modern platform APIs, and is not plug-and-play on this device. Port only vetted classes and retain notices.

### Native Core Text reference: Yuedu

- CoreTextPaginator, EPUBAttributedStringBuilder and FragmentGeometryStore provide detailed page layout and anchor geometry designs.
- ReaderPlaybackHighlight handles repeated identical text snippets by using a preferred chapter offset instead of always highlighting the first occurrence.
- Contains WKWebView fallbacks for fixed layout, SVG rasterization and live content, and JavaScriptCore for MathML. These features cannot simply be copied if the requirement is strictly zero JavaScript.
- MPL-2.0 generally requires preserving notices and making covered modified source files available under the relevant terms; do not copy into an MIT-only codebase without a deliberate licensing decision.

## Moby-Dick as the acceptance fixture

Read-only EPUB inventory: 434 members, 146 XHTML documents, 137 SMIL documents, 139 M4A resources, four CSS and four SVG resources, 10,181 SMIL text references. All 10,181 references resolve to an XHTML element ID in the source book. This is not yet a proof of native attributed-string range preservation.

First test: use existing RBArchiveService to read Moby-Dick, port a native libxml2 SMIL parser, and generate an immutable mapping from each fragment ID to a UTF-16 native text range. Compare all cue sources, time intervals and IDs against the current Minstrel parser. Next render one chapter with DTCoreText and measure layout against the current baseline. Only then implement native audio highlighting with AVFoundation.

Priority gates:
1. Build pinned DTCoreText 1.6.27 + compatible DTFoundation with our ARMv7 iOS 8 deployment target.
2. Port Readium SMIL semantics + W3C tests into an Objective-C unit-tested model.
3. Port Sheafs-style anchor mapping, prove all 10,181 XHTML IDs are mapped to correct nonempty text ranges.
4. Render Moby-Dick chapters with matching CSS, images, links and glyph geometry, compare to existing Minstrel.
5. Native playback uses AVFoundation media clock, handles multiple audio files, pause/seek, background and interruption events.
6. Repeated cold/warm device benchmarks, peak RSS, cue lag, one-hour playback and malformed-publication tests.
7. Keep existing original and native-host readers available as fallback until full acceptance.

## Shallow/sparse reference checkouts

Inspected on dev at:
  /home/pharshid/tools/minstrel-ios8-build/audit/full-native/

- DTCoreText-1.6.27 and other historical tags (1.6.20, 1.6.23, 1.6.26, 1.6.28)
- Yuedu, Sheafs, XMReader, ReadiumSwift, ReadiumGo

These are source references, not vendored or verified iOS 8 dependencies. Do not copy GPL/AGPL implementation files; honor BSD/MIT notices and MPL file-level obligations.

## Primary links

https://github.com/Cocoanetics/DTCoreText/tree/9d2d4d2
https://github.com/readium/swift-toolkit/tree/4a52c7f
https://github.com/readium/go-toolkit/tree/531b884
https://github.com/kad-air/sheafs/tree/2f90d64
https://github.com/hongfei0721/XMReader/tree/e59898a
https://github.com/CHANG-JUI-LIN/Yuedu-reader/tree/2b8cc95
https://github.com/w3c/epub-tests
https://github.com/w3c/epubcheck
