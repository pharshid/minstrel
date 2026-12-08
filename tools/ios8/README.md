# Linux build for iOS 8 (ARMv7)

This revival keeps Minstrel's 3.0.1 Cordova UI, EPUB reader and native
plugins. It does not depend on running the old Cordova CLI or Xcode on Linux.
The iOS application is intended for the existing legacy test device, not for
App Store distribution.

## Build

On dev, the existing compatible toolchain, SDK and signer are used by default:

    python3 tools/ios8/build.py

The IPA is written to ~/tools/minstrel-ios8-build/Minstrel.ipa.

Requirements: Python 3.12+, npm, the ARMv7-capable clang/ld toolchain at
~/tools/ipad-reader-build/toolchain/linux/iphone, iPhoneOS10.3.sdk under
~/tools/ipad-reader-build/sdk, and the existing ldid binary.
Override these paths with --toolchain, --sdk, --signer and --build.
The deployment target is explicitly iOS 8.0, armv7.

The builder fetches the published cordova-ios 3.8.0 npm tarball without
executing npm lifecycle scripts and verifies its pinned SHA-512 before
extracting it. It stages the original Minstrel resources and native code,
generates Cordova's plugin manifest and iOS config, and compiles the original
Objective-C plugins plus MiniZip. It links the platform's zlib rather than
the bundled historical zlib. A small private C compatibility shim addresses
missing public libc symbols in the trimmed SDK's linker stubs.
The IPA carries the Minstrel and Cordova license/notice files.

The existing device's installation policy accepted the locally built package.
An ordinary non-development/non-jailbroken iOS device may require normal
Apple provisioning; this is not an App Store distribution build.

## Shared USB library

On iOS, a library refresh creates file aliases under Documents/USB Books for
readable regular EPUBs in /var/mobile/Media/Downloads. This keeps the original
book in its existing location and lets the legacy reader use its normal
relative Documents paths. It never replaces existing files or deletes originals.
The shared directory must be readable by the app. Refresh after another USB
transfer; launch also refreshes the iOS library.

## Device testing

Build a separate instrumented package when needed:

    python3 tools/ios8/build.py --smoke-test

This creates Minstrel-smoke.ipa. It includes a test that is inactive unless the
app is launched with --minstrel-smoke. It opens the existing Moby-Dick EPUB,
navigates to Chapter 1, and attempts muted playback while checking native
AVAudioPlayer time and SMIL text IDs. The result is stored in
Documents/.minstrel-smoke.plist. The normal IPA does not contain this test hook.

Keep the existing Read Along installation and original EPUB intact.
Use the normal IPA for everyday testing. The old Cordova/WebView dependencies
and EPUB rendering path have not undergone a full security audit. EPUB
JavaScript is disabled by default; the generated native config does not grant
remote Cordova navigation. Use trusted local publications while evaluating this
legacy build.

## Verification on iPad mini 1 (iOS 8.4.1)

The first physical-device test established successful installation, app
launch, library scanning, and reading of the USB EPUB through a symbolic
link. A real-device muted Chapter 1 test then confirmed that the native audio
player advanced from 0.007 to 4.504 seconds and that the SMIL cursor advanced
from chapter-1.xhtml-s0 to chapter-1.xhtml-s2. Both elements carried the
active rbActive0 highlight class at their respective sample times.

The legacy selector helper treated the period in a SMIL fragment ID as CSS
syntax; exact DOM ID lookup and element-based scrolling fix this bug.
Full-book playback, interruptions, lock-screen behavior, and unrelated EPUB
formats remain to be tested.
