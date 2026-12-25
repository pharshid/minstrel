# Minstrel Text 0.40 development source package

This development source is based on the installed 0.39.1 build 41 baseline. It is not a release archive; export only from the final committed 0.40 tree.

Build 41 targets the iPad mini on iOS 6.1.3. The installable reader and isolated tests have different bundle identifiers. Keep the validation bundle separate from the personal library.

## Earlier iOS 8 baseline

Native development version **0.36**, build **36**, was installed in place on iPad mini 1, iOS 8.4.1. The playback drawer and separate Reading place / Resume audio buttons have been removed. Sleep and Follow are direct dock controls; Follow Off restores the manual reading anchor, Follow On reveals listening without autoplay, and Play remains independent. The dock is 48 pt at widths >=700 and 88 pt below 700, retaining 44-point targets. Host 13/13 (12 native C suites and two offline OPDS unit tests), reproducibility 159/159, reader 119/119, appearance 38/38, playback controls 32/32, position storage 42/42, and all four focused engine/player playback gates passed. Three saved reading positions survived the in-place upgrade and two paused launches; the isolated app was removed.

See [MILESTONE-0.36.md](MILESTONE-0.36.md), [VERIFICATION.md](VERIFICATION.md) and [0.36 evidence](tests/evidence/0.36-device-results.json) for exact scope and limits.

Source archives must be exported from the final committed Git tree. Record that commit and the resulting archive checksum with the export; this guide does not assign either value. Preserve the repository-relative paths below. The builder locates the repository root relative to `tools/ios8/full-native/build.py`, so moving only that directory to the archive root breaks its dependencies.

## Source archive manifest

Include the following paths, using an explicit file allowlist:

| Path | Included files |
| --- | --- |
| `tools/ios8/full-native/` | All `.c`, `.h`, `.m`, `.py`, `.md` and `.opf` files, including this guide, application and validation sources, fixture generators, host tests, and both experiment source directories. |
| `tools/ios8/full-native/RBOnlineCachePolicy.c`, `RBOnlineCachePolicy.h` | Portable direction-aware chapter ordering and free-space / measured-bandwidth-aware narration prefetch policy. |
| `tools/ios8/full-native/tests/test-online-cache-policy.c` | Boundary, direction, free-space and audio-slot regression tests for online cache policy. |
| `tools/ios8/full-native/tests/minstrel-suites.json` | Test names, flags, time limits and report paths shared by the host and the isolated validation app. |
| `tools/ios8/full-native/tests/evidence/0.40-caption-retry.json` | Explicitly selected sanitized caption/preview/transfer acceptance for the retry candidate. No raw device reports, private paths, credentials or publication contents. |
| `tools/ios8/full-native/tests/evidence/0.40-reader-update.json` | Subsequent ordinary-reader backup, host restore rehearsal, in-place update and preservation evidence for that exact candidate. Keep the earlier retry summary as a historical stage. |
| `tools/ios8/full-native/tests/evidence/0.40-local-keychain.json` | Sanitized local-device Keychain and cross-process acceptance; no private account, device identifier, signing key or profile. |
| `tools/ios8/full-native/tests/evidence/0.40-local-keychain-reader-update.json` | Sanitized local Keychain reader upgrade, fresh backup, restore rehearsal and startup review. |
| `tools/ios8/full-native/tests/evidence/0.40-cache-budget.json` | Sanitized host, deterministic build, and isolated-device bounded-cache verification. |
| `tools/ios8/full-native/tests/evidence/0.40-cache-reader-update.json` | Sanitized fresh backup, host restore rehearsal, in-place cache-reader upgrade and postlaunch preservation review. |
| `tools/ios8/full-native/tests/evidence/0.40-cache-r3-reader-update.json` | Sanitized atomic range-summary follow-up deployment and independent preservation review. |
| `tools/ios8/full-native/RBStorytellerJournal.c`, `RBStorytellerJournal.h`, `tests/test-storyteller-journal.c` | Dedicated immutable pending-position journal and host transaction/recovery fixtures. |
| `tools/ios8/full-native/RBStorytellerJournalValidation.m`, `RBStorytellerJournalValidation.h`, `tests/evidence/0.40-sync-journal.json` | Isolated native restart validation and sanitized results. |
| `tools/ios8/full-native/icons/` | Unmodified outlines from Tabler Icons v3.62.0 with their MIT license, and the script that converts them to `RBIconPaths.h`. The build checks that the header is current. |
| `tools/ios8/full-native/fonts/libron/` | Pinned upstream Libron v0.33 four standard TTF faces, OFL.txt and provenance README. These are app resources, not private media or generated build artifacts. |
| `tools/ios8/native/` | `RBArchiveService.h`, `RBArchiveService.m`, `RBArchiveService.limits.h`. |
| `cordova/src_plugins/readbeyond-plugin-unzipper/src/ios/MiniZip/` | `crypt.h`, `ioapi.c`, `ioapi.h`, `unzip.c`, `unzip.h`, `zip.c`, `zip.h`, with their source notices intact. |
| `tools/opds/` | `README.md`, `catalog.py`, `test_catalog.py`, `fixtures/feed.json`, `fixtures/feed.xml`. Both fixtures are required by the standard host runner. |
| `graphics/icon/ios/` | The six original Minstrel PNGs listed below, without image conversion. |
| Repository root | `README.md` and `LICENSE`. The builder packages the license as `Minstrel-LICENSE.txt`. |

Exclude `__pycache__`, bytecode, object files, executables, IPA packages, build directories, raw device reports, device backups, account/session data and private publication/audio files. Do not include `tests/evidence/` recursively. The release archive may additionally include an explicit selection of sanitized acceptance summaries for the exported version from that directory; record those exact files in the export manifest. Keep each historical summary with the release it tested. Collect fresh evidence for the exported 0.40 commit; do not carry historical device results forward as acceptance. Historical evidence links in the documentation may refer to files omitted from the source archive.

Do not bundle proprietary Apple SDKs or downloaded toolchains. The old Cordova UI, the other native bridge files, `Objective-Zip/`, the vendored `ZLib/` tree and `tools/ios8/build.py` are not dependencies of this native reader. The native builder compiles MiniZip's `ioapi.c` and `unzip.c`, uses its headers, and links the SDK's zlib. Optional MiniZip AES and bzip2 modes are not enabled.

### Original app icons

| File under `graphics/icon/ios/` | Pixels | Use |
| --- | ---: | --- |
| `icon-76.png` | 76 × 76 | iPad Home screen, 1× |
| `icon-76@2x.png` | 152 × 152 | iPad Home screen, 2× |
| `icon-40.png` | 40 × 40 | Spotlight, 1× |
| `icon-40@2x.png` | 80 × 80 | Spotlight, 2× |
| `icon-small.png` | 29 × 29 | Settings, 1× |
| `icon-small@2x.png` | 58 × 58 | Settings, 2× |

These existing PNGs are fully opaque. The builder copies them into the app root and sets `CFBundleIcons` and `CFBundleIcons~ipad`, with primary-icon base names `icon-small`, `icon-40` and `icon-76`.

## Build prerequisites

Use Python 3.7 or later and Git. Supply an ARMv7 iOS toolchain directory containing `bin/clang`, a compatible Apple iPhoneOS SDK, and an `ldid` signer. The current build defaults name an iPhoneOS 10.3 SDK; `--sdk`, `--toolchain` and `--signer` select the locally available paths. The default builder targets `armv7-apple-ios6.1` and checks API availability at compile time. The `--ios6` switch explicitly selects that same profile. Use `--ios8` for the optional `armv7-apple-ios8.0` target. Each configuration relies on the SDK's frameworks, libxml2, zlib and SQLite.

Two external source checkouts are required under `--refs`:

| Directory | Upstream tag | Required commit |
| --- | --- | --- |
| `DTCoreText-1.6.27` | `1.6.27` | `9d2d4d2296e5d2d852a7d3c592b817d913a5d020` |
| `DTFoundation-1.7.5` | `1.7.5` | `988a96d96e2136eecdfdf0b308f8d4cd7a748cf9` |

The direct builder clones missing checkouts from `https://github.com/Cocoanetics/DTCoreText.git` and `https://github.com/Cocoanetics/DTFoundation.git`. It then verifies each exact commit and rejects a modified checkout. Keep their Git metadata. A prepopulated `--refs` directory permits building without fetching them. The builder applies compatibility fixes only to staged copies, and copies DTCoreText's `default.css` and both dependency licenses into the app.

If preparing dependencies before using the host runner, create the parent refs directory and run:

```sh
git clone --depth 1 --branch 1.6.27 https://github.com/Cocoanetics/DTCoreText.git /absolute/path/to/minstrel-refs/DTCoreText-1.6.27
git clone --depth 1 --branch 1.7.5 https://github.com/Cocoanetics/DTFoundation.git /absolute/path/to/minstrel-refs/DTFoundation-1.7.5
```

## Build for iOS 6.1.3

Use the default target or pass `--ios6` to the builder, host runner or reproducibility checker. The switch selects the older deployment target for compilation, linking and the app manifest. This profile uses the classic user interface, foreground transfers, AVAudioPlayer for local audio and AVPlayer for streams. Use separate output directories for each flavor.

```sh
n=tools/ios8/full-native
python3 -B "$n/build.py" --ios6 --build /path/to/reader6
python3 -B "$n/build.py" --ios6 --validation-bundle --build /path/to/validation6
python3 -B "$n/tests/run-host.py" --ios6 --repro
python3 -B "$n/tests/check-reproducible.py" --ios6 --validation-bundle
```

## Build the ordinary app

Run from the extracted repository root, replacing the absolute paths with local prerequisites and a dedicated output directory:

```sh
python3 tools/ios8/full-native/build.py \
  --build /absolute/path/to/minstrel-build \
  --refs /absolute/path/to/minstrel-refs \
  --toolchain /absolute/path/to/armv7-ios-toolchain \
  --sdk /absolute/path/to/iPhoneOS10.3.sdk \
  --signer /absolute/path/to/ldid
```

The builder replaces the output directory's `stage` subdirectory. It produces `MinstrelText-unsigned.ipa` and signed `MinstrelText.ipa`. The ordinary bundle identifier is `local.dev.minstreltext`; the display name is Minstrel Text. Installation and launch require a device that accepts the resulting development signing. Compilation alone does not establish installation, visible behavior or device acceptance.

## Use an isolated bundle for device tests

For automated native validation, use a separate output directory and append `--validation-bundle` to the build command:

```sh
python3 tools/ios8/full-native/build.py \
  --validation-bundle \
  --build /absolute/path/to/minstrel-validation-build \
  --refs /absolute/path/to/minstrel-refs \
  --toolchain /absolute/path/to/armv7-ios-toolchain \
  --sdk /absolute/path/to/iPhoneOS10.3.sdk \
  --signer /absolute/path/to/ldid
```

This creates `local.dev.minstreltext.validation`, displayed as Minstrel Checks. Use this bundle for tests, with generated fixtures and fresh reports as described in [VERIFICATION.md](VERIFICATION.md). With no mode file, the Home Screen icon opens the [USB test runner](REMOTE-VALIDATION.md). The reader bundle omits this runner, its callback URL and its suite manifest. See [R1 fixture instructions](R1-FIXTURES.md). Keep validation documents separate from the ordinary reader's data; a passing validation bundle does not establish ordinary-app deployment.

## Host checks and reproducibility

The host-only checks need a C99 compiler plus host libxml2 and SQLite development headers/libraries. They use local `pkg-config` metadata when available. `CC`, `CPPFLAGS`, `CFLAGS`, `LDFLAGS` and `SQLITE_FLAGS` can provide alternative host settings. Do not mix Apple SDK headers into a host C compilation.

```sh
CFLAGS='-O2 -Wall -Wextra -Werror' \
  python3 tools/ios8/full-native/tests/run-host.py
```

This runs 24 native C suites, 111 offline Python tests and a synthetic SQLite recovery check. It needs no iOS SDK, signer, device or external DT source checkout.

For host checks, a build and two-path reproducibility verification together:

```sh
CFLAGS='-O2 -Wall -Wextra -Werror' \
  python3 tools/ios8/full-native/tests/run-host.py \
  --build /absolute/path/to/minstrel-build \
  --repro \
  --refs /absolute/path/to/minstrel-refs \
  --toolchain /absolute/path/to/armv7-ios-toolchain \
  --sdk /absolute/path/to/iPhoneOS10.3.sdk \
  --signer /absolute/path/to/ldid
```

Unlike direct `build.py`, this runner requires both dependency checkout directories to exist before its optional build/reproducibility steps. The builder still verifies their commits and clean state. `--repro` compares every object and both signed and unsigned IPAs from two fresh staging paths; it does not execute native iOS assertions. The runner's optional builds use the ordinary bundle. To compare validation bundles, invoke `tests/check-reproducible.py` directly with `--validation-bundle` and the same refs/toolchain/SDK/signer options.

## Check the iOS 6 packages

Run this after building both apps from the same commit.

```sh
python3 -B tools/ios8/full-native/tests/verify-ios6-delivery.py reader/MinstrelText.ipa checks/MinstrelText.ipa
```

The check compares ARMv7 and deployment metadata, bundle IDs, version numbers, embedded guides, templates, fonts and validation resources. The device installer remains responsible for accepting the signature.

## Optional fixture and report tools

The archive-only ABZ, CBZ, catalog and plain-text fixture generators use the Python standard library. `make-background-fallback-fixture.py` additionally requires `ffmpeg` with AAC encoding; `make-smil-fixtures.py` reuses that generated audio fixture. The `tests/make-audiobook-fixtures.py` generator, introduced in 0.26, requires existing `ffmpeg` (AAC and libmp3lame) and `ffprobe`; it creates synthetic MP3, chaptered M4B and two-track ABZ fixtures with a checksum/codec manifest. Include this generator, `RBStandaloneAudioSession.h/.m`, and `RBAudiobookValidation.h/.m` through the source allowlist above; do not bundle generated audio or private media. Some reader/library fixtures and playback experiments take a caller-provided EPUB with narration; include the generator code, not that private source media, in the archive. `tests/export-device-report.py` requires `pymobiledevice3` and a separately authorized device connection. These optional tools are not prerequisites for the host-only suites or for compiling the app.
