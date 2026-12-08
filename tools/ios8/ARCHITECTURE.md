# Minstrel iOS 8 modernization

## Decision and scope

Preserve the Minstrel renderer and its EPUB/SMIL semantics. Use a native UIKit
host, native services, and a narrow request/result interface. Keep the proven
Cordova build available until the native host passes real-device regression
tests. The native host is an experiment, not the current production reader.

Target: iPad mini 1, ARMv7, iOS 8.4.1. Objective-C ARC, UIKit, GCD,
AVFoundation, MediaPlayer, SQLite3, NSXMLParser/libxml2, and system zlib are
the intended native stack. No OS upgrade or unsupported SwiftUI/React Native
dependencies. Keep UIWebView for fidelity while evaluating WKWebView
separately. iOS 8 lacks WKWebView's iOS 9 local-file read-access API.

## Repository layout and responsibility boundaries

- Existing cordova/src_minstrel/www: retained book renderer, navigation,
  pagination, SMIL interpretation, settings and application UI.
- Existing cordova/src_plugins: retained original publication, filesystem
  and AVAudioPlayer implementations; original extraction is retained for
  Cordova fallback and legacy metadata/cover handling.
- native/RBArchiveService.h,m: independent, queue-confined indexed archive
  service using MiniZip and system zlib, with per-member atomic replacement,
  CRC and length checks, 64 KiB buffers, free-space and extraction limits.
- native/RBArchiveAdapter.inc: translates the existing renderer's archive
  request/result contract to the native service.
- native/RBService.h,m: request/result and host-context interfaces for
  legacy native services, independent of the Cordova SDK.
- native/MainViewController.h,m: UIKit host and restricted adapter,
  approved routes/actions, path checks, background queue and lifecycle.
- native/AppDelegate.h,m: native application lifecycle and local imports.
- native/bridge.js: ES5 request batching and callbacks, page lifecycle.
- build.py: selectable Cordova 3.8.0, Cordova 4.3.1 or native staging.
  Native staging adapts the retained plugin sources and substitutes the
  independent archive service. Other domain services remain to be extracted.
- tests/native-bridge.test.cjs: host-side module, request, callback, media
  status and lifecycle contract test.

## Build and reproduction

The default build remains Cordova 3.8.0. Use a separate output directory
and bundle ID for development, never overwrite the existing reader.

    python3 tools/ios8/build.py --cordova 4.3.1 --build ~/tools/minstrel-ios8-build/audit/cordova4 --bundle-id local.dev.minstrel43 --smoke-test
    python3 tools/ios8/build.py --cordova native --build ~/tools/minstrel-ios8-build/audit/native --bundle-id local.dev.minstrelnative --smoke-test
    node tools/ios8/tests/native-bridge.test.cjs ~/tools/minstrel-ios8-build/audit/native/stage/Payload/Minstrel.app/www/native-bridge.js

Both Cordova packages are pinned by SHA-512. The native build has no
Cordova runtime or Cordova native classes, but retains legacy service
contracts and web-based UI. The test package must remain separate from
the production build.

## Actual device evidence

The two Cordova benchmark builds passed the muted Chapter 1 test on
the actual iPad, including audio clock advancement and DOM highlight
changes. These are single runs from page-load completion; not controlled
cold-cache averages.

| Variant | Chapter ready | Peak process RSS | Binary bytes | Playback |
|---|---:|---:|---:|---|
| Cordova 3.8.0 | 16.762 s | 70754304 | 351568 | Pass |
| Cordova 4.3.1 | 14.733 s | 67534848 | 359152 | Pass |
| Native, document identity fix | 13.704 s | 62713856 | Not recorded | Pass |
| Native, optimized archive + fixtures | 9.465 s | 63107072 | Not recorded | Pass |
| Native, optimized archive repeat | 9.330 s | 67936256 | Not recorded | Pass |

The transport failure was resolved by checking the top-level application
location and document identity rather than UIWebView.request (which can
refer to an iframe). Native callbacks and wakeups are scoped to a page
identity; previous-page callbacks are rejected. No native idle polling
was added. Repeated short Chapter 1 playback and DOM highlight tests pass.

The native archive service passes eight on-device synthetic tests: index,
filtered extraction, atomic replacement, missing member rejection, CRC
failure preserving the existing file, unsafe member rejection, symlink
member rejection, and no partial file left behind. An earlier test crash
was diagnosed as an autoreleased NSError escaping a nested pool and
corrected. Peak RSS varied; the tests do not establish controlled cold-cache
or long-duration performance. Raw reports: audit/native/result.json,
archive-optimized-with-fixtures.json, document-identity-pass.json, and
archive-result.json in the external build directory. The test build accepts
--minstrel-smoke --archive-test to run fixtures; normal builds exclude them.
The normal native package was built and installed under its separate bundle
ID. The Cordova 3.8 fallback was rebuilt successfully. Do not promote the
native variant until the remaining regression and security gates pass.

## Architectural gates before feature development

1. Transport: document identity and short playback gate now pass. Complete
   explicit bounded queues, acknowledgments, cancellation, timeout
   handling and stale callback rejection. Test repeated page transitions,
   malformed messages, unknown methods and restart. Avoid idle polling
   unless measured and justified. Preserve the old working build.
2. Extract true native services, independent of web view and legacy
   plugin classes. Typed publication IDs and asset identifiers replace
   path-based requests; explicit permissions prevent arbitrary reads or
   writes. Treat EPUB contents as untrusted. Do not expose a generic
   JavaScript execution service or raw filesystem operations to book
   content. The current native prototype still shares the renderer DOM
   with the UI; its route and path checks are not a complete isolation
   or security solution. Use only trusted local books in this build.
3. Archive handling: indexed access, member/destination validation, size
   limits, free-space reserve, per-member atomic extraction and CRC checks
   now pass the synthetic tests. Complete cancellation, aggregate cache
   eviction, metadata/cover migration, filesystem race hardening and tests
   for broader EPUB/CBZ/ABZ compatibility. The current policy caps archives
   at 20,000 members, members at 256 MiB and extraction jobs at 2 GiB.
   These compatibility limits are intentional and should be configurable
   only through validated native policies.
4. Introduce a native playback session/state machine and a native
   media clock -> SMIL cue -> renderer event pipeline. Test seeks, rate
   changes, adjacent and noncontiguous clips, chapter transitions, remote
   controls, background behavior, interruption recovery and memory
   warnings. Preserve active playback on memory warnings. Compare
   AVAudioPlayer and AVPlayer using actual measurements.
5. Native SQLite repository with transaction-based progress, stable
   publication IDs, migration of legacy path-keyed positions and rollback.
   No duplicate EPUBs. Use native UIKit for library and app chrome while
   retaining HTML/CSS for book content.
6. Establish repeated cold/warm timing, memory, CPU and cue latency
   tests plus one-hour playback and crash/restart tests. Use EPUB2/3,
   reflowable/fixed-layout, malformed ZIP/SMIL and CBZ/ABZ fixtures. Evaluate
   WKWebView only after the current renderer and services are stable.

No feature expansion, production replacement, OS upgrade or repository
push in this stage. Existing app, user files and original EPUB remain
untouched. Temporary benchmark apps are retained separately.
