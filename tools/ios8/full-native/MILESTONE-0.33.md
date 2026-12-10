# Minstrel Text 0.33 - dock correction and continuous section reading

**Status: installed development build.** Minstrel Text 0.33, build 33, is installed in place on iPad mini 1 (iOS 8.4.1). All planned focused acceptance gates passed.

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
| Fresh reader UI | 119/119 passed, including 35/35 playback controls, 26/26 captions and 12/12 secondary UI assertions. Four continuous section seams had zero measured offset drift. |
| Appearance | 31/31 passed, including uninterrupted narration during dock reflow. |
| Focused playback | Engine listening 20/20; AVAudioPlayer listening 17/17; P0 35/35 on each backend. Both listening runs completed actual background/foreground transitions in the same process (11.703 s and 11.102 s). |
| Ordinary application | 0.32 to 0.33 in place; database byte-identical immediately after installation. Two paused normal launches and final row/integrity checks passed. The isolated test bundle was removed. |

The reader validation now exercises forward/reverse continuous boundaries with untimed and timed fixtures, preloading/attachment offsets, independent listening positions, mirrored thumb-control geometry, short-section extent and restoration to paged mode. Control checks exercise night-theme layer rendering, compact targets and inactivity collapse. All new reader and control assertions passed in the final build. An initial manual validation failed because the idle-collapse test left the dock collapsed before registering the expansion callback counter; the test setup was corrected and the reader and appearance suites rerun. No production behavior changed.

The initial engine listening attempt passed 19 pre-return checks but timed out during foreground return because the developer connection failed. A controlled device restart and developer disk image remount restored the connection; the user dismissed a system iCloud prompt that prevented the test app from becoming active. Fresh runs of all four focused gates then passed. The ordinary 0.32 database was byte-identical after the restart and before installation. After upgrading to 0.33, two normal launches (9.609 s and 2.806 s) started paused with an empty engine queue, and all stored rows except update timestamps were retained. Only the installed isolated validation bundle was uninstalled; both test bundle identifiers are now absent.

Continuous reading is a bounded adjacent-section window, not a single unlimited whole-book layout. Promotion occurs after drag/deceleration settlement; previews remain read-only before promotion. It retains the native scroll indicator, rather than adding a custom draggable scrollbar. Physical touch ergonomics, actual night-theme visual inspection, VoiceOver speech, long-duration playback, standalone audiobook regression, catalog regression and a new reboot-restoration test of installed 0.33 remain separate gates.

Signed ordinary IPA SHA-256: 02931df26d2418d36fc1866f27c0d1783d2c16331565c6b56f46e7efc1c1e85d.

Signed validation IPA SHA-256: 500ddc7bc6b7b5d7d7f1f5e7663c8d4ed087955ea956bf773fe699423db23837.

Identical executable SHA-256: daeaf1853e645e5c6ecff99ccbac85161e86dfbcfc98008f87d0cd3bab7a0b89.

See tests/evidence/0.33-device-results.json.
