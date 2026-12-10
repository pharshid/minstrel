# Minstrel Text 0.34 - quieter reader chrome

**Status: styling candidate.** The isolated Minstrel Checks 0.34 build is installed and shows the night-mode expanded-dock preview. The ordinary reader remains 0.33.

The physical photographs of 0.33 showed visually crowded 44-point control frames and heavy chrome. This change separates graphic shapes from hit areas, not reading behavior. Inactive toolbar and transport icons are borderless. Active icons and secondary text actions use inset stretchable theme plates with explicit normal, pressed, selected and disabled backgrounds. Primary play/pause has a 32-point visual plate within the original target; the native slider uses a 24-point image with a 14-point visible thumb. The sleep indicator is six points and non-interactive. Navigation arrows use the same inset chip vocabulary. Reader dividers have reduced opacity. The narration overlay uses 0.18 alpha in night mode and 0.22 in day/sepia; the existing cue geometry is unchanged. Dock dimensions, touch frames, continuous section windows, page layout, position storage and audio engine behavior are unchanged.

## Fresh verification

| Gate | Result |
| --- | --- |
| Native and offline host suites | 14/14 passed |
| Reproducibility | 159 objects and signed/unsigned ordinary IPAs matched |
| Reader UI | 119/119 passed, including four zero-drift continuous seams |
| Control assertions | 38/38 passed, including actual rendered edge samples, smaller thumb and reduced highlight alpha |
| Appearance | 31/31 passed, including active narration across dock reflow |
| Night visual preview | Physical screenshot of expanded dock and short timed passage inspected |
| Ordinary application | 0.33 retained; 0.34 candidate only |

The first style validation run failed an old badge-coordinate assertion that expected the former eight-point dot at x31. The assertion now locates the indicator by its stable identifier and checks visibility, containment, size and non-interception of touches. The corrected final validation binary passed. An initial reproducibility attempt overlapped that source edit; a fresh complete reproducibility run passed with the final exact executable.

The screenshot inspection covers the synthetic fixture in portrait, not all orientations or actual finger interaction. Full focused playback and normal ordinary startup acceptance have not been repeated for this candidate. See tests/evidence/0.34-device-results.json.

Ordinary IPA SHA-256: d6ae46d0ef1d0dee009d7449fe3b374c5e2da401c2ae5ef032a0dc5efcab791e.

Validation IPA SHA-256: 057c367d3449588b5446d83635be358ac85d40ea9e4d2296e1141ab82de39e09.
