# Minstrel Text 0.27 — compact reader chrome and side-margin navigation

| Release field | Value |
| --- | --- |
| Date | 10 December 2026 |
| Target | iPad mini 1 / iPad2,6, ARMv7, iOS 8.4.1 |
| Application | Version 0.27, build 27 |
| Branch | `ios8-modernization` |
| Starting revision | `3d9a904` — accepted 0.26 release |
| Status | Installed in the ordinary app; automated UI, playback-regression, data-preservation and cleanup gates passed |

## Design change

The full-width page footer consumed a dedicated 44-point row below the reading canvas. On iPad widths it is removed. Previous/next page controls move to the left and right reading margins as 44 × 44 point circular controls. A 48-point horizontal inset leaves a four-point gutter around each target, preventing the controls from covering text. The page counter moves to the chapter line in the header. In full-screen mode it becomes a small bottom-center indicator in the reading margin, while the exit control remains at the upper right.

The header is reduced from 56 to 52 points while retaining 44-point toolbar targets. The reader keeps the former footer's space: at 768- and 1024-point widths, the measured reader viewport gains 48 vertical points (44 points from removing the footer and four from the header refinement). At widths below 600 points, the original 44-point footer layout remains as a responsive fallback rather than compressing the reading column or shrinking touch targets.

The page arrows remain discoverable, labeled and reachable; page status remains visible. The reading page map and rendered image bounds use the same adjusted insets. The change does not alter EPUB parsing, reading/listening position storage, narration ownership, standalone audio or the audiobook session introduced in 0.26.

## Implementation

- `main.m`: responsive reader layout, header/page-counter placement, side-margin navigation, full-screen exit affordance and matching render bounds.
- `RBReaderUIValidation.m`: assertions for 44-point page controls, side-margin separation, footer removal at iPad widths, narrow-width fallback and reader-height accounting.
- `build.py`: version/build metadata advanced to 0.27/27.

## Verification

| Gate | Result | Evidence |
| --- | --- | --- |
| Host regressions | Passed | 12 C suites and two offline OPDS Python tests |
| ARMv7 ordinary and validation builds | Passed | 159 objects each; both identify as 0.27/build 27 |
| Reproducibility | Passed | Two independent staging builds; all 159 objects and signed/unsigned ordinary IPAs matched |
| Reader UI | Passed | 97/97 assertions, including responsive footer removal and side navigation |
| Captions and secondary UI | Passed | Captions 26/26; secondary UI 11/11; Keychain fallback 4/4 |
| Appearance | Passed | 29/29, including full-screen entry/exit and anchor preservation |
| Library/catalog | Passed | 40/40 |
| EPUB playback regressions | Passed | 10/10 across AVAudioEngine and AVAudioPlayer: P0, listening policy, transitions, prepared resources and lifecycle |
| EPUB background return | Passed | Both lifecycle runs exceeded 60 seconds and returned to the original process and narrated cue |
| Selection and captions previews | Passed | Two observation-only system screenshot captures; hashes and run IDs in device evidence |
| Ordinary app upgrade | Passed | 0.26 → 0.27 in place; schema-5 database byte-identical immediately after installation |
| Normal launches | Passed | Two distinct processes; 3.129 s and 2.942 s to ready; both started paused and preserved stored rows |
| Validation cleanup | Passed | Isolated validation bundle removed; ordinary 0.27 remained installed; 4/4 cleanup assertions |

The sanitized, run-bound results are in [0.27-device-results.json](tests/evidence/0.27-device-results.json). The ordinary app's saved rows were compared before and after installation and through both launches; the normal `updated` timestamp is excluded from row-content comparisons.

Ordinary signed IPA SHA-256: `d9de18cf018a37c6f6393ef61c2bced3464d788b3b7b00e2eb8114b81016a6fe`. Ordinary and validation executables are identical at SHA-256 `48d1a474dbb00f4a43fc6e5e901b76750895ab4cdf08487a706e0ae042df2e43`.

## Remaining limits

This milestone verifies automated layout and accessibility geometry, not manual touch comfort or VoiceOver speech/gesture behavior. Physical accessory input, actual competing audio interruptions, long-duration endurance and reboot restoration remain separate acceptance tasks. The 44-point side controls are enabled only when the responsive iPad layout removes the footer; narrow layouts retain the footer. The player transport remains 88 points on wide layouts to preserve its 44-point slider and control targets.
