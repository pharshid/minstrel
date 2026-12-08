# Milestone 0.11 — per-book reading appearance

Baseline bf31538 (0.10). Candidate reading-v11d, installed and tested on
iPad mini 1 (iPad2,6), iOS 8.4.1. The five requested appearance features
are implemented. This is a validated appearance candidate, not a fully
accepted regression release: the existing content suite has an open
viewport assertion and the final normal-launch observation was blocked.

## Implementation

- RBBookAppearanceStore persists validated preferences per existing
  publication reading key in NSUserDefaults. No reading-position database
  migration is required. The former global RBReadingAppearance value is
  retained as the fallback for books without their own settings. The
  identity is tied to the local file fingerprint; replacing the EPUB can
  yield a new identity. Reset affects only the selected book.
- Native Aa settings expose typeface, text size, line spacing, theme,
  side margins (16–96 pt), top/bottom margins (8–48 pt), an optional
  brightness override (10–100%), orientation lock, and fullscreen.
  Done applies settings; Cancel discards the draft.
- Render-affecting changes re-render on the existing worker. Display-only
  changes avoid EPUB rendering. Settings persist only after successful
  application. Margin changes update the native content view width;
  the staged DTCoreText compatibility patch fixes its inset setter.
- RBBrightnessSession temporarily owns a foreground screen-brightness
  override. It restores the previous value on resign-active or book
  switch and avoids overwriting an intervening external change. System
  brightness is the default. Restoration after process termination is
  not guaranteed by this ownership mechanism.
- Orientation lock uses supported public UIKit orientation masks and
  shouldAutorotate, with no forced private-API rotation. It holds the
  current orientation; unlock permits normal rotation.
- Fullscreen hides the regular chrome and transport, but retains page
  controls and an accessible exit. Narration continues.
- The reader retains an exact reflow anchor across repeated reflow,
  restoration and Resume Reading instead of reducing the saved offset
  to the incidental first glyph of a newly laid-out page.

## Device evidence

The dedicated appearance suite passed all 28 checks on reading-v11d.
Run ID 8B7BDF18-0DD3-47F9-ABA8-BF58BD2B91C9. It uses isolated test
preferences and an isolated SQLite position database.

Normal text width 696 pt; with 80 pt side margins 608 pt.
Normal reader height 712 pt; fullscreen 980 pt (37.6% increase).
The actual UIScreen brightness property was changed and restored from
0.2134067863 to the original 0.2134067863 in the same process, including
explicit invocation of the lifecycle methods. Simulated external
brightness changes were also tested. A real foreground/background
roundtrip for this new behavior has NOT been verified.

The muted real-book narration clock advanced from 0.04644 to 3.08825
source seconds through an appearance change. Independent positions,
native settings controls, Cancel, fullscreen entry/exit, public lock
masks, two-book setting isolation and reopening were verified. A new
preferences repository instance read the saved options. Cross-process
preference restoration remains unverified. Reset recovered the exact
saved anchor 6053. Physical rotation and live VoiceOver interaction
remain unverified.

An earlier candidate failed the settings-control inspection because
accessory views had not yet entered the cell hierarchy. A subsequent
candidate exposed anchor loss across reopening and reset. The final
appearance suite passed after these corrections.

The existing native-reader content regression on the same installed
candidate did NOT pass. Run ADC9E545-DA59-43B4-88CB-3970FC70BA9F stopped
at viewportReflowPreservesAnchor after passing the font, text and
typography-anchor checks. Its rotation check captures the new page's
first visible glyph (5666), while the reader retains the earlier exact
anchor (6053). This explains the likely assertion discrepancy, but it
is not sufficient to declare that the rotation regression is resolved.
The suite must be reviewed and rerun. Later content checks were not
reached. Further validation work was blocked by the tooling.

Before/after exports of the ordinary native-reading.sqlite were
byte-for-byte identical during isolated validation. The two uploaded
fixture EPUBs were removed. The original book still has 1,235,991,820
bytes. Available storage at the final check: 5,278,146,560 bytes.

The verified candidate is installed; the final normal-launch attempt
and one retry failed because the developer DTX capability handshake
timed out. The normal paused reading screen therefore could not be
confirmed remotely. A normal app launch should be used for manual
acceptance, without any validation flags.

## Build and evidence

    python3 tools/ios8/full-native/build.py --build ~/tools/minstrel-ios8-build/audit/full-native/reading-v11d

Prepare the standard reader fixture and its timed companion with
tests/make-reader-fixture.py, using --source-epub with the local source
book. Upload the two fixtures and use --verify-native-appearance.
Export native-appearance-result. The existing --verify-native-reader-ui
suite also needs to pass before promotion to a full release.

IPA SHA256:
    e1c3e3c8938d2100d4a920af765c65a523667f416fb2e718538beb46f27b397c

The IPA passed ZIP integrity, ARMv7, iOS 8.0 minimum deployment, and
the bundled-interface/direct-linkage checks for Cordova, WebKit and
JavaScriptCore. Full build logs, IPA and raw device reports:
    ~/tools/minstrel-ios8-build/audit/full-native/reading-v11d/

Next: resolve the existing viewport assertion, confirm a normal
launch, and validate appearance across an actual process restart and
app switch. Then resume P1 with sleep timer and automatic rewind.
