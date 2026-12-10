# Minstrel Text 0.32 - accessible controls and continuous reading

| Field | Value |
| --- | --- |
| Installed development version | 0.32, build 32 |
| Target | iPad mini 1 / iPad2,6, ARMv7, iOS 8.4.1 |
| Baseline | b1dc0707057cba6c89aa8e8e5f2f0d2d4faa9113 (0.31) |
| Status | Ordinary app installed in place; database preserved; one final validation assertion and normal launch remain pending |

## Changes

- Shared on/off styling for Follow pages, expanded More, captions and full-screen buttons. Selected controls use a restrained accent background, clearer border and selected accessibility trait; off controls use a neutral outline. The reading-settings UISwitch controls use the book accent for On, separator color for Off and a consistent thumb.
- Full-screen is directly reachable from a persistent 44-point toolbar button. In full screen, that same accessible control remains visible as Exit full screen. The More menu and Appearance > Display switch remain alternate entry points. VoiceOver receives an explicit Enter/Exit label, On/Off value and hint.
- Continuous reading is an opt-in per-book preference available in More and Appearance > Display. It scrolls vertically through the full section, displays the scroll indicator, retains text selection across the full section, updates the visible text anchor and saves the position after scrolling. Previous/Next controls and accessibility actions move approximately one screen; at section boundaries they navigate to the adjacent section. Page-by-page reading remains the default. Reflow and mode changes preserve the current reading anchor and do not seek or autoplay narration.
- Continuous reading is stored in the validated per-book appearance options and does not trigger an unnecessary Core Text rerender.

## Build and verification

| Gate | Result |
| --- | --- |
| Host regression | 12 native C suites and 2 offline OPDS Python tests passed (14 total). |
| Reproducibility | 159/159 native objects compared; signed/unsigned ordinary IPAs reproduced. |
| Device reader UI | 108/108 top-level assertions passed on the physical iPad. |
| Toggle controls | Follow and More selected-state styling passed; UISwitch visual styling passed in the completed reader run. The additional settings-switch option-update assertion is in the final validation binary but awaits a fresh manual run. |
| Full screen | Persistent entry/exit button, 44-point target, visible state and VoiceOver label/value passed. |
| Continuous reading | Vertical scrolling enabled, anchor advanced, full-section selection scope and return to paged mode without changing saved reading/listening positions passed. |
| Ordinary deployment | 0.31 to 0.32 in place. The 40,960-byte database was byte-identical immediately after installation; all three saved reading positions and all stored rows were preserved. |

Signed ordinary IPA SHA-256: 8129d3245a85ecbc22b33cd5081bcc5112323588bdfe5e75f91e8166eabe49e0.
Signed validation IPA SHA-256: 692b68e1065fac97298348fd4200269610827082515b0aa41b21e2e5b239bae2.
Identical native executable SHA-256: 40f16955930adf541565298256ac03296e3d4c920f1835ddf3850bd044c544a8.

See the sanitized 0.32 evidence in tests/evidence/0.32-device-results.json.

## Remaining device checks

The iOS 8 DVT launch service currently returns SBLaunchFailure/DTXProtocolError, although USB pairing, installation proxy, House Arrest and screenshots remain available. The final validation IPA contains an additional test for the Appearance switches actually changing their options. The previous Minstrel Checks process may still be running from the earlier validation build. Force-close Minstrel Checks from the iPad app switcher, then tap it again to run the final 0.32 reader UI suite. The ordinary Minstrel Text app is already 0.32; its database is intact. A fresh ordinary startup report and second launch remain unverified.

The focused P0/listening EPUB matrix was not repeated for 0.32. The prior 0.31 playback results are historical, not fresh 0.32 acceptance. Physical touch ergonomics, spoken VoiceOver, accessories, prolonged locked playback and reboot restoration remain pending.
