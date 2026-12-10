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
| Fresh reader UI | 119/119 passed, including 35/35 playback controls, 26/26 captions and 12/12 secondary UI assertions. Four continuous section seams had zero measured offset drift. |
| Appearance | 31/31 passed, including uninterrupted narration during dock reflow. |
| Focused playback | Engine listening: 19 checks passed before foreground return; actual background observed. Final return check and remaining three gates are pending because DVT launch/handshake failed. |
| Ordinary application | Version 0.32 retained, database integrity OK, three saved reading positions present. |

The reader validation now exercises forward/reverse continuous boundaries with untimed and timed fixtures, preloading/attachment offsets, independent listening positions, mirrored thumb-control geometry, short-section extent and restoration to paged mode. Control checks exercise night-theme layer rendering, compact targets and inactivity collapse. All new reader and control assertions passed in the final build. An initial manual validation failed because the idle-collapse test left the dock collapsed before registering the expansion callback counter; the test setup was corrected and the reader and appearance suites rerun. No production behavior changed.

The manual launch restored intermittent developer access. The corrected reader run and fresh appearance report are retained. The engine listening gate entered the background, but two foreground-return requests failed with DTX handshake timeouts. Repeat the unfinished focused playback gates once developer access is usable; ordinary upgrade and normal-launch verification remain gated. The ordinary database was re-read after validation and is byte-identical to the 40,960-byte baseline.

Continuous reading is a bounded adjacent-section window, not a single unlimited whole-book layout. Promotion occurs after drag/deceleration settlement; previews remain read-only before promotion. It retains the native scroll indicator, rather than adding a custom draggable scrollbar. Physical touch ergonomics, actual visual appearance, VoiceOver speech and long-duration playback remain separate gates.

Signed ordinary IPA SHA-256: 02931df26d2418d36fc1866f27c0d1783d2c16331565c6b56f46e7efc1c1e85d.

Signed validation IPA SHA-256: 500ddc7bc6b7b5d7d7f1f5e7663c8d4ed087955ea956bf773fe699423db23837.

Identical executable SHA-256: daeaf1853e645e5c6ecff99ccbac85161e86dfbcfc98008f87d0cd3bab7a0b89.

See tests/evidence/0.33-device-results.json.
