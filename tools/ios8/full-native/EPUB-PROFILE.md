# EPUB compatibility on the native iPad reader

An EPUB can pass the package check and still have a page that the reader cannot display. The library checks the container, manifest, reading order and required members. It does not open every chapter or decode each image, font and audio track during that check.

The **regular reader** uses DTCoreText for reflowable XHTML. The **workspace** keeps a separate index for each occurrence of a spine item. It handles fixed pages, repeated resources and shared media overlays. Workspace text views and timing information offer a subset of the regular reader’s controls.

## Package and reading order

| Feature | Behavior and fallback |
| --- | --- |
| EPUB 2 and 3, namespaces | The container and OPF readers recognize the standard namespace URIs regardless of prefix. They also accept consistently unqualified legacy containers and packages. Names in a foreign namespace cannot replace required sections. A wrong package namespace or an unresolved spine ID fails inspection. |
| EPUB 3 navigation and EPUB 2 NCX | The regular reader first tries the declared XHTML contents. When it yields no usable entries, the reader tries the NCX named by the spine. It supplies a filename-based title for a chapter without a usable label. The workspace prefers a present navigation item, otherwise it tries the declared NCX. A malformed navigation file can leave its navigation list empty. Use the reading order. An absent navigation file referenced as a spine item is a missing required section. |
| Repeated resources and nonlinear entries | Repeated references to a single XHTML file and distinct IDs pointing to the same file require the workspace. Each occurrence has a separate position. A path alone can be ambiguous. Nonlinear entries remain in the model. |
| Shared SMIL | Shared overlays require the workspace. The page loader matches timing references by resource path and fragment. The regular reader uses one overlay per timed chapter for synchronized playback. A missing SMIL member or unknown overlay ID is a package error. A non-SMIL overlay is unsupported. Shared-overlay timing inspection does not guarantee playback. |
| Multiple packages | A container with multiple rootfiles receives a further-inspection result. The publication model examines up to 16 package paths. A valid primary rendition does not certify the others. |
| Embedded fonts | A regular font manifest entry can pass inspection. The regular renderer uses its configured faces and platform fallback. Embedded publisher fonts are not extracted into the regular structure cache. Choose an available or separately imported font if glyphs are missing. |
| Font obfuscation and encryption | The reader rejects books containing `META-INF/encryption.xml`. It distinguishes recognized IDPF or Adobe font obfuscation declarations for OTF, TTF and WOFF files from other protection declarations. It cannot open those books using a substitute face. Obtain an unprotected edition. |

## Page content

| Feature | Behavior and fallback |
| --- | --- |
| Tables | The regular reader separates cell text in reading order. In **Links & media**, the table view repeats merged values across occupied cells. The table index covers up to 64 tables per chapter and 500 rows, 32 columns and 200,000 cell-text units per table. Large or nested layouts can lose structure. The workspace offers linear text or basic positioned content. |
| Raster and SVG pages | The workspace treats JPEG, PNG, GIF and SVG spine items as fixed pages. The static SVG decoder needs a bounded viewBox or dimensions and accepts up to 2 MiB. It handles a limited set of shapes, paths, groups and image elements. Unsupported drawings can yield an image placeholder or a page error. Inline SVG inside XHTML has no guaranteed vector rendering. Use a static raster alternative with descriptive text for complex artwork. |
| Fixed XHTML and mixed layout | A fixed page needs numeric viewport width and height plus supported images or positioned text. The workspace can pair eligible pages and respects right-to-left page progression. Complex CSS, out-of-bounds elements and missing viewport data may cause a warning or a page error. |
| Mixed direction and CJK | The source scanner preserves logical character order, including supplementary UTF-16 pairs. Glyph coverage, line breaks, bidirectional shaping and selection geometry depend on installed fonts and the renderer. A right-to-left page progression setting determines page order only. Verify mixed-language paragraphs on the target iPad. |
| Ruby annotations | There is no dedicated ruby layout. Base text and pronunciation may appear consecutively. Provide a plain-text reading when annotation placement matters. |
| Vertical text | Native views do not provide vertical writing-mode layout. Text can appear in horizontal source order. Use a horizontal edition or a fixed page image when the vertical arrangement conveys meaning. |
| MathML | There is no dedicated math layout engine. Tokens can flatten or disappear. Supply a textual formula or an accessible image fallback in the EPUB. |
| Active content | The regular reader can reject a section containing scripts, embedded objects, frames or nonlocal image and stylesheet resources. The workspace skips unsupported active and embedded media and can show a notice. Use a static, local edition. |

## Regression checks

Run `python3 -B tests/test-epub-profile.py` from this directory. The script creates ephemeral ZIP fixtures and compiles the existing [inspection adapter](tests/reliability-inspect.c) plus a [source probe](tests/test-epub-profile.c). It uses the same host compiler and libxml2 discovery as the native host tests. It does not use a device or network.

- The package tests call [RBPackageInspection.h](RBPackageInspection.h) on actual member bytes. The test adapter checks simple sibling member names. The app also resolves paths and applies media restrictions in [RBPackageInspection.m](RBPackageInspection.m).
- The source tests call [RBCatalogFields.c](RBCatalogFields.c), [RBSMILTree.h](RBSMILTree.h) and [RBBookSearch.c](RBBookSearch.c). They check metadata namespace handling, cue references and times, UTF-16 source offsets, and excluded regions. The standalone source scanner skips tables, SVG and MathML. The app’s **Find in Book** instead searches [rendered chapter text](FULL-TEXT-SEARCH.md).
- Navigation fixtures check header acceptance and XML parsing. Font and audio entries are synthetic metadata fixtures. These tests do not verify TOC presentation, font decoding, rendered page geometry, audio playback or screen-reader output.

For device acceptance, compare the NCX fallback, chapter labels, page order, repeated occurrence navigation, table headings, image alternatives and overlay timing with the source EPUB. Check CJK glyphs, ruby, vertical text, formulas, reading direction and selection handles in portrait and landscape, including after a font change. Keep an unsupported-layout warning or a visible fallback distinct from a successful visual rendering test.
