# Minstrel Text 0.31 - pagination and table-detail refinement

| Field | Value |
| --- | --- |
| Installed development version | 0.31, build 31 |
| Target | iPad mini 1 / iPad2,6, ARMv7, iOS 8.4.1 |
| Source baseline | 861e6d78a50a24b323f945dc458878079e8e4618 (0.30) |
| Status | Isolated reader UI acceptance and ordinary in-place deployment passed |

## Changes

- Paragraph-aware pagination now identifies rendered paragraph intervals from the unchanged text. A page may split a paragraph only when at least two rendered lines remain on both sides. The page selector still requires whole-line boundaries and non-overlapping ink. If those constraints cannot be met, it uses continuous scrolling rather than produce a clipped or one-line widow/orphan page. Saved text anchors remain based on the original rendered UTF-16 text.
- The dedicated table-detail screen now presents each source row as a set of labeled value cards. Compact widths stack the cards; wider layouts use two columns. Heading/value heights are measured and wrapped, merged/truncated notices are retained, and the row's accessible label includes each column heading and value.
- The inline reading-surface table fallback is unchanged; structured card rendering applies to the dedicated table-detail screen.
- The isolated Minstrel Checks bundle can now run the reader UI suite after a normal SpringBoard launch with no command-line arguments. This is a fallback for the host's unavailable iOS 8 DVT launch service; the ordinary app is unaffected.

## Fresh verification

| Gate | Recorded result |
| --- | --- |
| Host and reproducibility | 14/14 host suites; 159/159 native objects and signed/unsigned ordinary IPAs reproduced. |
| Reader | 102/102 top-level checks; playback controls 30/30, secondary UI 12/12, captions 26/26. |
| Page geometry | Default 11 pages / 311 lines, enlarged typography 22 pages / 373 lines. All mapped glyph ink fits. Six within-paragraph page cuts retain at least two lines on each side; first/middle/last masks checked at both settings. |
| Table detail | Both sample rows retain three labeled cards with measured text bounds, non-overlap and correct accessibility labels. |
| Ordinary deployment | 0.29 to 0.31 in place. Database byte-identical across installation; integrity OK and three saved position rows retained through two paused normal launches and cleanup. |
| Validation cleanup | Both isolated test bundles removed; ordinary 0.31 remains installed. |

Signed ordinary IPA SHA-256: 0e3bf81b1c301068eaffe567e66e849aa5bcc03025ab941891703c63a4f3886e.
Signed validation IPA SHA-256: 6ed76f0f5ce3742b9474066aa21c7ec7f8e7650a4281eb55157541dbce60cdac.
Identical native executable SHA-256: bc7ca62cf873f9f266f7cc31d19907797e408a11da98f56ff3de987beec2bd63.

See [sanitized 0.31 evidence](tests/evidence/0.31-device-results.json). The user launched Minstrel Checks from the Home screen after an Instruments capability handshake failure. The resulting fresh reader report passed. The two ordinary launch commands subsequently returned DTX reporting errors, but distinct fresh startup run IDs and independently queried process IDs verified each process. Ready times were 3.209 s and 2.643 s; both started paused with an empty engine queue. No reboot was performed.

## Remaining limits

The default fixture now occupies 11 pages rather than 10 to protect paragraph boundaries. Larger blank margins can result from the two-line policy. Inline reading-surface tables remain simplified; the new table detail was validated programmatically, not by a clean screenshot of that view. Actual physical touch and rotation, VoiceOver speech, broader EPUB CSS/layout coverage, accessories, extended locked playback and reboot restoration remain separate gates. The 0.30 appearance/catalog and focused EPUB playback suites are historical evidence, not fresh separate 0.31 suites.
