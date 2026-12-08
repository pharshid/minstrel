# Milestone 0.12 — sleep timer and automatic rewind candidate

Baseline: installed 0.11 appearance candidate (dceb4f7).
Runtime: dev. Target: iPad mini 1, ARMv7, iOS 8.4.1.
This milestone has passed source/build and portable policy checks only.
It has not been installed or executed on the device.

## Reflow correction

Commit 6ee4cad preserves the saved anchor as the reference for repeated
viewport changes. The content regression now requires that exact anchor
to remain in the visible page at both viewport sizes and that the
retained offset itself does not drift. It no longer uses the incidental
first glyph of a reflowed page as the saved target. Explicit navigation
and narration-follow scrolling invalidate obsolete retained anchors.
The separate reading-v11-reflow candidate builds successfully. The
original device regression has not been rerun and remains open.

## Listening policy

RBListeningPolicy.h is a Foundation-free state model. The reader's
existing common-mode timer observes its deadlines while audio is active,
including background audio execution. It also checks on lifecycle
events, explicit playback actions and before automatic chapter handoff.

- Sleep choices: Off, 5/10/15/30/45/60/90 minutes or end of the current
  listening section. A countdown starts on selection and includes pauses.
- Countdown expiry consumes the timer before issuing pause, including
  pending decoder loads and interrupted sessions. This clears pending
  automatic playback/resume intent. A natural section-end stop intercepts
  the normal automatic chapter advance.
- The active timer is book-session scoped; it is canceled on book switch,
  terminal playback failure and the end of continuous narrated sections.
  It is not persisted across process termination.
- Automatic rewind choices: Off (default), 5/10/15/30 source seconds.
  The selected preference persists globally. An explicit pause or sleep
  stop supplies a one-use rewind ticket; explicit resume after at least
  five elapsed seconds consumes it. It is not applied on ordinary
  automatic interruption recovery, and a manual seek invalidates it.
- Rewind stays within the current listening section, clamped to its
  start. Each backend uses its existing source-frame/time seek map, in
  a single seek-and-play operation. Interrupted or unavailable decoders
  retain the ordinary explicit Play path.
- After sleep at a section boundary, explicit Play with no eligible
  rewind advances normally rather than restarting that section. At a
  terminal boundary no new audio is started automatically.
- The Sleep button and native selection sheet expose timer and rewind
  settings, with remaining-minute/end indicators and accessibility
  values. The control layout checks include the new button.

The countdown uses both system uptime and elapsed wall time. A forward
wall-clock change may cause early expiration. There is no system alarm
or extra background task solely for the timer. If iOS suspends the app
while audio is not executing, the deadline is checked when execution
resumes. Main-thread work can delay delivery; this is not a hard
real-time audio cutoff. Actual background expiry must be validated on
the device before release.

## Validation

Portable C policy test: 53/53 assertions passed, with -Wall -Wextra
-Werror. The same 53 passed with undefined-behavior sanitization.
Cases include exact expiration, cancellation, rearming, clock changes,
section boundaries, preservation of a stopped boundary, one-shot
rewind, minimum pause duration, invalid input, position mismatch, start
clamp, manual seek and book switch.

The integrated 0.12 build compiled 124 native source files. Its changed
reader, control, backend and validation sources reported no compiler
warnings. Package ZIP integrity, minimum iOS 8.0, ARMv7, background audio
declaration and absence of bundled JavaScript/HTML interface and direct
Cordova/WebKit/JavaScriptCore linkage all passed.

## Reproduce host checks

From the repository root:

    cc -std=c99 -O2 -Wall -Wextra -Werror tools/ios8/full-native/tests/test-listening-policy.c -lm -o /tmp/minstrel-listening-policy
    /tmp/minstrel-listening-policy
    python3 tools/ios8/full-native/build.py --build ~/tools/minstrel-ios8-build/audit/full-native/reading-v12-candidate

## Pending device acceptance

Once normal developer-service access returns, retain the original app
and reading data, verify the separate 0.11 reflow candidate, and run the
existing appearance/content and independent-position regressions.
The 0.12 native listening validation is compiled into the candidate,
not yet executed:

- --verify-native-listening
- --verify-native-listening --audio-player-fallback
- --verify-native-listening-background
- --verify-native-listening-background --audio-player-fallback

The test launches use an isolated position database, muted original
book audio, and no ordinary preference writes. The foreground suite
checks the new control layout, 2x timed pause, frozen clock, one-use
rewind, manual seek cancellation, canceled countdown, end-of-section
stop and correct successor resume. For the background mode, wait until
native-listening-progress.plist reports readyForBackground, switch to
another app, remain away for at least seven seconds, then return.
The harness arms a three-second timer upon the actual background
notification and checks that the audio stopped before foreground
return. Export native-listening-result.plist. These acceptance
procedures are prepared, not passing device evidence.

At the start of this work, the iPad responded to storage queries and
the EPUB was still 1,235,991,820 bytes. Developer DTX capability
negotiation continued to time out. No app installation, app removal,
book change or ordinary position modification was made. The installed
0.11 candidate has not been replaced.

Candidate IPA:
    ~/tools/minstrel-ios8-build/audit/full-native/reading-v12-candidate/MinstrelText.ipa
SHA256:
    61137b24f05998088642aa31895dccd258e8cddbf7f74516720b7612e9f1087a

Evidence: tests/evidence/0.12-candidate-results.json
