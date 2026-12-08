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
- Existing cordova/src_plugins: retained original archive, publication,
  filesystem and AVAudioPlayer implementations.
- native/RBService.h,m: request/result and host-context interfaces for
  legacy native services, independent of the Cordova SDK.
- native/MainViewController.h,m: UIKit host and restricted adapter,
  approved routes/actions, path checks, background queue and lifecycle.
- native/AppDelegate.h,m: native application lifecycle and local imports.
- native/bridge.js: ES5 request batching and callbacks, page lifecycle.
- build.py: selectable Cordova 3.8.0, Cordova 4.3.1 or native staging.
  Native staging adapts the retained plugin sources; it does not yet
  extract their business logic into independently compiled domain modules.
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
| Native experimental | Not established | Not established | 252160 | Fail |

The native app installs, launches, discovers the shared EPUB and parses
Moby-Dick metadata. Host-side bridge tests pass. On-device EPUB startup
stalls when legacy UIWebView loses asynchronous bridge notifications.
A module export problem was corrected; the wakeup retry experiment
still failed. Last device report records a timeout in phase 1 with
extracts.xhtml selected, no active audio, and pending service callbacks.
Do not promote this variant to production or claim a playback or
performance improvement. Raw reports are in the audit build directories.

## Architectural gates before feature development

1. Stabilize the transport: characterize page generations, lost
   notifications and asynchronous reply delivery on iOS 8. Implement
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
3. Harden archive handling: directory containment and symlink checks,
   bounded sizes and cache budgets, atomic extraction, CRC validation,
   cancellation and bounded streaming buffers. Replace repeated archive
   scans with an indexed publication access layer.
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
