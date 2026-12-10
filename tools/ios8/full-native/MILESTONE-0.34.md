# Minstrel Text 0.34 - quieter reader chrome

**Status: installed development build.** Minstrel Text 0.34, build 34, is installed in place on iPad mini 1 (iOS 8.4.1). All planned focused acceptance gates passed.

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
| Focused EPUB playback | Engine listening 20/20; AVAudioPlayer listening 17/17; P0 35/35 on each backend. Both listening runs completed actual background/foreground transitions in the same process (10.858 s and 10.961 s). |
| Ordinary application | 0.33 to 0.34 in place; database byte-identical immediately after installation. Two paused normal launches and final row/integrity checks passed. The isolated test bundle was removed. |

The first style validation run failed an old badge-coordinate assertion that expected the former eight-point dot at x31. The assertion now locates the indicator by its stable identifier and checks visibility, containment, size and non-interception of touches. The corrected final validation binary passed. An initial reproducibility attempt overlapped that source edit; a fresh complete reproducibility run passed with the final exact executable.

The screenshot inspection covers the synthetic fixture in portrait, not all orientations or actual finger interaction. All four focused EPUB playback gates passed without a developer-service restart. The 40,960-byte ordinary database was unchanged during validation and immediately after installation; all three saved reading positions and all stored rows except update timestamps were retained through two paused normal launches (3.244 s and 2.664 s). The isolated validation app was removed. Extended lifecycle, standalone audiobook and full catalog regression, a device reboot with 0.34 installed, landscape visual inspection and spoken VoiceOver remain unverified. See tests/evidence/0.34-device-results.json.

Ordinary IPA SHA-256: d6ae46d0ef1d0dee009d7449fe3b374c5e2da401c2ae5ef032a0dc5efcab791e.

Validation IPA SHA-256: 057c367d3449588b5446d83635be358ac85d40ea9e4d2296e1141ab82de39e09.

## Subsequent supplemental acceptance

Fresh tests of the exact 0.34 executable later closed the catalog, extended EPUB lifecycle and standalone MP3/M4B/ABZ playback and process-relaunch gates. See [supplemental acceptance](MILESTONE-0.34-SUPPLEMENTAL.md) and its sanitized results. Physical rotation/touch/VoiceOver, device reboot and other hardware-only checks remain separate. The original signed release is unchanged.

The later [hardware acceptance](MILESTONE-0.34-HARDWARE.md) closes ordinary reboot restoration and genuine engine audio-session interruption. It retains the failed remote sleep attempt and the pending physical checks.
