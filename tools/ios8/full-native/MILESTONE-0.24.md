# Milestone 0.24 — inline text selection and glyph hit-test crash correction

The reported 0.23 touch crash was reproduced in a symbolicated iPad crash report: main-thread EXC_BAD_ACCESS in DTCoreTextGlyphRun stringIndices, called by the native tap-to-narration target. The pinned upstream implementation dereferenced the optional CoreText direct string-index pointer. The staged dependency patch uses the documented copying APIs for indices, positions and advances, handles empty glyph runs and guards indices. The upstream checkout is unchanged.

Normal reading no longer opens a duplicate text controller on long press or the Select toolbar action. Selection is drawn on the existing rendered page, with draggable endpoints and the native iOS editing menu. Copy uses the exact selectable spelling. Define uses the installed iOS dictionary; Highlight saves directly to the existing annotation store. Existing notes remain editable from Notes & Highlights. Selection is cleared by page changes, reflow, scrolling, chapter replacement and backgrounding. A tap on an active selection dismisses it rather than starting narration.

## Verification

The first isolated 0.24 build passed 85/85 native reader checks on iPad2,6/iOS 8.4.1, including eight new assertions for in-page selection, actual glyph hit testing, drag extension, copy, Define dispatch, highlight and cleanup. The earlier popup assertions were replaced with in-page checks. The copy assertion uses an isolated named test pasteboard, not the user's general clipboard. Native gesture targets were driven programmatically; actual finger gestures and the displayed dictionary entry remain manual gates.

The final build additionally refactors the normal catalog sign-in controller for an explicitly requested debugger launch with a validated HTTPS origin. It does not retrieve or return approval codes or credentials. All 14 host suites and 153/153 reproducibility checks passed; the ordinary and validation executables match. The repeat final isolated upload timed out. USB reattachment reset pairing, so final physical verification and ordinary installation remain pending. The ordinary database was backed up and passed integrity checks with three saved position rows before testing.

Source commit: 9c7d6fdae4b8a66f2582a07e122154c54c6196b5.

Final normal IPA: /home/pharshid/workspace/minstrel-builds/reader-selection-v24-20261209/reader/MinstrelText.ipa.
SHA-256: aeaa4e09bbec3f37ed366bc3c1140cf549fa9eb1cd2b996230c90b82151a779d.

The ordinary reader has not been upgraded. The first 0.24 device acceptance does not constitute final-build or manual finger-gesture acceptance. Real authenticated production-reader synchronization remains pending.

[Evidence](tests/evidence/0.24-selection-results.json).
