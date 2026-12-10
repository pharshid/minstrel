# Minstrel Text 0.30 - reader UI polish candidate

| Field | Value |
| --- | --- |
| Candidate | 0.30, build 30 |
| Target | iPad mini 1 / iPad2,6, ARMv7, iOS 8.4.1 |
| Baseline | 4040cddf5369659672bf46ac02b18a04c34db3e1 (0.29) |
| Status | Isolated device acceptance passed; ordinary 0.29 remains installed |

## Changes

- Correct duplicate DTAttributedTextView insets in the reproducible staged dependency. UIScrollView owns the single horizontal and vertical inset; the text layouter does not apply the same inset again. Preserve saved appearance options. Effective iPad side margins have a 56-point minimum and 760-point maximum text column; the narrow-width cap preserves at least 180 points of text width when feasible.
- Use pixel-rounded typographic and actual Core Text ink geometry in RBPageMap. Choose whole-line cuts with no neighboring ink overlap, blank both page margins using scroll-view child masks, keep selection handles above those masks, and exclude out-of-scope text hit testing. Oversized lines/attachments or inseparable ink fall back to continuous scrolling. No publication text is removed or re-encoded.
- Move the 44-point page controls four points inward, keep an eight-point minimum gap to the reading column, refine header and chapter text sizing and provide full-screen exit clearance. Retain the 52/104-point playback dock and 52-point header.
- Consistent native template icons, centered typeface icon, restrained button outlines and corner radii, clear selected states, aligned menu icon/text columns and measured wrapped labels. Appearance preview and setting rows size to their displayed font and controls.

## Fresh verification

| Gate | Recorded result |
| --- | --- |
| Host and reproducibility | 14/14 host suites; 159/159 native objects and signed/unsigned ordinary IPAs reproduced. |
| Reader | 101/101, nested playback controls 30/30, secondary UI 12/12. |
| Page geometry | Default 10 pages / 311 lines, enlarged typography 22 pages / 373 lines. Complete coverage and safe ink boundaries on all pages; actual masks checked on first, middle and last page in each layout. |
| Menu geometry | Long title/detail wrapping, aligned columns and selection/accessory fit at 320, 540, 768 points. |
| Appearance and catalog | Appearance 31/31; catalog 40/40. |
| Focused EPUB | P0 35/35 per backend, listening 20/20 engine and 17/17 player. |
| Visual review | First and middle observation-only system screenshots reviewed; visible leading/trailing lines complete. Appearance result screenshot also reviewed. Clean final-page, settings-modal and expanded-dock previews blocked by DVT connection errors. |
| Ordinary deployment | Deferred. Ordinary 0.29 still installed, database integrity OK. Both isolated test bundles retained. |

Signed ordinary candidate IPA SHA-256: `29f46b59be9e34729cbe989a61927befe77ad8402188b8b63277585ceffda5d0`. The [sanitized evidence](tests/evidence/0.30-device-results.json) binds the exact artifacts and tests.

## Remaining limits

The sample fixture and screenshots do not prove every possible EPUB layout is free of clipping. The middle-page screenshot shows a whole but lone paragraph-ending line at its start; widow/orphan control is a separate refinement. Complex inline tables remain simplified text; the dedicated table view is unchanged. Actual physical rotation, touch ergonomics, spoken VoiceOver, accessories, prolonged locked listening and reboot restoration remain pending. The full standalone audiobook and extended playback regression matrices were not repeated.

The final ordinary upgrade was intentionally not attempted after iOS 8 Instruments lost its capability handshake. The USB device remained paired and the developer image mounted; restarting the host USB daemon did not recover Instruments. Complete normal-launch and saved-position integrity verification before declaring 0.30 installed.
