# Minstrel Text 0.31 - pagination and table-detail refinement

| Field | Value |
| --- | --- |
| Candidate | 0.31, build 31 |
| Target | iPad mini 1 / iPad2,6, ARMv7, iOS 8.4.1 |
| Baseline | 861e6d78a50a24b323f945dc458878079e8e4618 (0.30) |
| Status | Builds and host/reproducibility checks pass; isolated device suite awaits manual launch |

## Changes

- Paragraph-aware pagination now identifies rendered paragraph intervals from the unchanged text. A page may split a paragraph only when at least two rendered lines remain on both sides. The page selector still requires whole-line boundaries and non-overlapping ink. If those constraints cannot be met, it uses continuous scrolling rather than produce a clipped or one-line widow/orphan page. Saved text anchors remain based on the original rendered UTF-16 text.
- The dedicated table-detail screen now presents each source row as a set of labeled value cards. Compact widths stack the cards; wider layouts use two columns. Heading/value heights are measured and wrapped, merged/truncated notices are retained, and the row's accessible label includes each column heading and value.
- The inline reading-surface table fallback is unchanged; structured card rendering applies to the dedicated table-detail screen.
- The isolated Minstrel Checks bundle can now run the reader UI suite after a normal SpringBoard launch with no command-line arguments. This is a fallback for the host's unavailable iOS 8 DVT launch service; the ordinary app is unaffected.

## Build verification

| Gate | Result |
| --- | --- |
| Host regression | 12 native C suites and 2 offline OPDS Python tests passed (14 total). |
| Reproducibility | 159/159 native objects compared; signed and unsigned ordinary IPAs reproduced. |
| Candidate artifacts | Ordinary IPA SHA-256: 97162a70a78215c92cbf0342acd8ff8a00ba165793e934595373c3195bbdebcb; validation IPA SHA-256: 2e20bc9e905b3574cda905d406191b83a11d1204fb4ab1c0268947f79bb8adda. Their executables are identical: 42a123b4e0667b1742a038de82b63c389d62b6428380ac55a209f923e3acc855. |
| Device setup | 0.31 Minstrel Checks installed and 29 synthetic fixtures pushed. |
| Ordinary app | Still 0.29; database integrity OK, 3 saved reading-position rows. |

## Device acceptance still required

The DVT service currently times out before it can launch or foreground the app. USB pairing, AFC reads, screenshots and installation proxy work. The isolated 0.31 validation app has been installed so it can be started manually from the iPad Home screen. A normal launch automatically opens the synthetic reader fixture and starts the complete reader UI suite. It writes Documents/native-reader-ui-progress.plist and Documents/native-reader-ui-result.plist. After the user launches Minstrel Checks, read the final report and require every top-level and nested check to pass, especially defaultPagesKeepWholeGlyphsAndBlankMargins, largeTypeReflowKeepsWholeGlyphsAndBlankMargins, nativeTableCardsWrapAndExposeAccessibleColumnValues and widowOrphanSafe in the page-boundary details.

The ordinary 0.29 app has not been replaced. Do not promote 0.31 until the manual test report passes and the ordinary app's saved positions are rechecked after the in-place upgrade.

## Remaining limits

The inline table fallback is still simplified. Full EPUB CSS/layout fidelity, physical touch/rotation, spoken VoiceOver, accessories and long-duration locked playback require separate acceptance. The 0.31 device UI suite is pending; build success is not device acceptance.
