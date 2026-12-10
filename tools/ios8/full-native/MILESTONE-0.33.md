# Minstrel Text 0.33 - dock correction and continuous section reading

**Status: development candidate.** Installed only in the isolated Minstrel Checks bundle on iPad mini 1 (iOS 8.4.1). The ordinary Minstrel Text app remains 0.32.

## Changes

- Explicit transparent state backgrounds and custom themed dock buttons suppress the legacy system selected-button fill. Expanded More uses a close icon. Compact Follow: On/Off, Sleep, Reading place and Resume audio controls retain 44-point targets. The wide dock is 48 points compact and 96 points expanded; a four-point gap separates it from the reader. Narrated reading has at least 24 points of bottom clearance outside full screen.
- Expanded controls collapse after ten seconds of inactivity, except during scrubbing, dragging, scrolling, selection, modal presentation, busy work or VoiceOver operation. The narrow three-row layout retains its touch targets.
- Continuous reading prepares bounded adjacent section previews. A reader can scroll forward or backward through the boundary. On scroll settlement, the adjacent chapter is promoted into the active renderer, translating the visible offset and preserving independent reading/listening semantics. Nonlinear spine items are skipped. Generation checks discard obsolete preparations. Preview failure leaves explicit navigation available.
- On wide continuous-mode readers, paired up/down buttons near the lower edge advance by overlapping screens. More includes a per-book option to move them to the opposite side. Native vertical scrolling and the transient scroll indicator remain available. Full-screen entry/exit remains accessible.
- A content-height floor allows a short active section to align at its own start. Previous-section preview extent is not included in reading padding.

## Verification

| Gate | Result |
| --- | --- |
| Host tests | 14/14 passed: 12 native suites, 2 offline catalog tests. |
| Build reproducibility | 159/159 objects and signed/unsigned ordinary IPAs reproduced. |
| Validation installation | Final 0.33 validation IPA installed; 29 synthetic fixture transfers verified by exact readback. |
| Fresh device reader, appearance and listening gates | Pending. Automated launch services failed. Existing reports belong to older builds. |
| Ordinary application | Version 0.32 retained, database integrity OK, three saved reading positions present. |

The reader validation now exercises forward/reverse continuous boundaries with untimed and timed fixtures, preloading/attachment offsets, independent listening positions, mirrored thumb-control geometry, short-section extent and restoration to paged mode. Control checks exercise night-theme layer rendering, compact targets and inactivity collapse. These new assertions are compiled, not yet observed passing on the iPad.

Force-close Minstrel Checks in the iPad app switcher and launch it from its icon to run the final validation binary. Obtain a fresh report rather than relying on an earlier run ID. Require successful fresh reader, appearance and focused playback checks before ordinary upgrade and normal-launch verification.

Continuous reading is a bounded adjacent-section window, not a single unlimited whole-book layout. Promotion occurs after drag/deceleration settlement; previews remain read-only before promotion. It retains the native scroll indicator, rather than adding a custom draggable scrollbar. Physical touch ergonomics, actual visual appearance, VoiceOver speech and long-duration playback remain separate gates.

Signed ordinary IPA SHA-256: a1a5d4aa6f264e26a991aad64073a5ceb4641c421943e5149ee679f31c049a4e.

Signed validation IPA SHA-256: 73ae6bda664f7a452cb1e6417be9ea552d16ae207f1a32ed3692b8926bafc0c6.

Identical executable SHA-256: 74d4f404cb3e96f08228401e00d81fe44f292279661074ba3d9bede275e563ed.

See tests/evidence/0.33-device-results.json.
