# Minstrel Text 0.9: playback controls and independent positions

P0 implementation milestone, 2026-12-08. Target: physical iPad mini 1
(iPad2,6, ARMv7, iOS 8.4.1); minimum deployment target remains iOS 8.0.
The application remains `local.dev.minstreltext`, with native Core Text/UIKit
reading, AVAudioEngine playback, and the replaceable AVAudioPlayer fallback.
The installed build is v9j. Automated acceptance and ordinary restoration passed;
physical rotation, headphone controls, and VoiceOver still require observed testing.
The [roadmap](ROADMAP.md) preserves the user's remaining priorities.

## Reader behavior

| Action | Result |
|---|---|
| Playback speed | 0.5–2×, with common presets and 0.05× adjustments; the ordinary app remembers the global rate. |
| Tap narrated text | Starts the matching SMIL cue and enables follow; untimed text, margins, whitespace, and native links do not start narration. |
| Seek slider | Previews while dragging and commits once on release; cancellation restores the current clock. |
| Visible skip buttons | Back 15 seconds and forward 30 seconds on the chapter's source timeline. |
| Resume Reading | Restores the independent reading anchor, turns follow off, and leaves narration playing or paused as it was. |
| Resume Listening | Reveals the listening cue, resumes its audio, and enables follow. |
| Follow | Controls whether narration moves visible text; revealing the current cue does not itself seek. |
| Page, section, or local-fragment navigation | Moves the reading position and turns follow off while the listening timeline continues independently. |

Time labels, persisted offsets, skips, and seeks use original source seconds at
every speed. Reading a different chapter, including an untimed section, does not
replace the active listening chapter. Selection, image, table, and footnote
panels retain audio and turn follow off so the underlying reading location stays
stable. Appearance changes preserve the text anchor and existing audio session.

When following narration reaches an untimed linear section, autoplay stops and
the reader enters reading mode there. The saved audio anchor remains available
through Resume Listening. The footer distinguishes an available saved listening
position from an actively loaded audio timeline.

## Playback and persistence

Both implementations expose the same finite, clamped `playbackRate` contract.
The engine uses `AVAudioUnitTimePitch` with zero pitch shift; a graph opened at
1× bypasses the effect. Once a live graph uses time stretching, returning to 1×
keeps that effect active so changing bypass cannot discard buffered audio.
AVAudioPlayer enables rate adjustment before preparation and applies the same
rate to current and prepared players. Backend replacement retains the selected
rate and a coherent requested source anchor while the decoder is preparing.
The engine reports rendered source frames directly; changing consumption speed
does not multiply the reported position again. Explicit seeks reset the position
floor so backward seeking remains available. Queues stay bounded, and the end
drain accounts for the time effect and output-route latency.

Apple documents pitch-preserving 0.5–2× adjustment for
[AVAudioPlayer.rate](https://developer.apple.com/documentation/avfaudio/avaudioplayer/rate)
and the required [enableRate ordering](https://developer.apple.com/documentation/avfaudio/avaudioplayer/enablerate).
The engine separately controls [TimePitch rate](https://developer.apple.com/documentation/avfaudio/avaudiounittimepitch/rate)
and [pitch in cents](https://developer.apple.com/documentation/avfaudio/avaudiounittimepitch/pitch).

The host now separates displayed chapter state from listening chapter/cues.
Audio chapter advancement starts independently of follow-text rendering; an
asynchronous text completion cannot issue a delayed, unconditional autoplay.
Automatic follow display waits for audio readiness, then runs asynchronously
after the backend has installed its clock. Background playback defers that layout
entirely; foreground restoration reveals the latest listening chapter and cue.
Queued display work checks publication, generation, current target, and follow
intent again before applying. Untimed stops likewise retain a reading target for
foreground display. Manual navigation cancels obsolete automatic display intent.
Clock callbacks update only the listening anchor. Explicit reading actions update
the reading anchor, preventing follow, seeking, reflow, or generic saving from
overwriting the user's manual reading position.

`RBReadingPositionCoordinator` stores both anchors, follow state, and resume mode.
SQLite migration adds the listening chapter and text anchor without discarding
legacy `chapter`, `textAnchor`, cue, resource, or offset values. Legacy timed rows
initially share a chapter; untimed rows have no audio anchor. Both positions save
atomically, invalid writes leave the previous row intact, and reopening does not
repeat the migration's initial chapter-copy operation.
Legacy rows resume at the reading anchor while retaining follow for later playback.
Paused cue publication and foreground restoration preserve that reading page;
automatic scrolling requires listening resume intent or active playback.
Explicit Follow and Resume Listening select listening intent. Play and seeking do
so when follow is enabled. This closes a same-chapter paused-restore edge case
where cue zero could otherwise replace a later saved reading page.

## Device evidence and acceptance gates

These are individual test results, not a claim of full EPUB or legacy-product
parity. Automated audio tests are muted. Source-node PCM comparison establishes
the unchanged 1× scheduling path; it cannot establish time-stretched output pitch.
The speed validator measures engine PCM after TimePitch and before mixer muting.
AVAudioPlayer pitch follows Apple's API contract; this harness does not capture
its acoustic output. Synthetic interruptions and direct control invocations are
identified separately from observed system events and physical interactions.

| Current acceptance gate | Recorded result |
|---|---|
| Engine reader workflow, v9j | PASS: 35 host checks, 16 storage/model checks, and 19 controls/hit-testing checks, including all four legacy paused-restore regressions; peak RSS 29,429,760 bytes; run `E2C4E7D2-F55F-438D-A5B1-F8318799E248`. |
| Forced AVAudioPlayer reader workflow, v9j | PASS: 35 host checks, 16 storage/model checks, and 19 controls/hit-testing checks, including all four legacy paused-restore regressions; peak RSS 29,913,088 bytes; run `0DBA0F37-6747-4710-94D0-98DB21A66A25`. |
| Speed/recovery/interrupted-seek suite, v9i | PASS: 11/11 cases in 95 seconds; peak RSS 32,612,352 bytes; run `B43C3453-5956-48B8-883D-5C85A8F550C8`. |
| Native content/reader UI fixture, v9j | PASS: full content fixture, including the deferred timed-to-untimed reading target and retained Resume Listening; peak RSS 29,204,480 bytes; run `2AAD5591-193A-4360-9441-65337E3E3072`. |
| Engine 600-second, 2× background endurance and foreground follow, v9i | PASS: 600.038098 seconds actually backgrounded at 2×, 1199.255329 source seconds advanced against 1200.076196 expected, error −0.820867119 source seconds within the unchanged ±2.0-second gate; prepared handoff 0.117778709 wall seconds, decoder ready, zero underruns/fallbacks; peak RSS 28,438,528 bytes; run `E8AB7AB5-7607-4F6D-B9C7-C2796056EB72`. |
| Player background lifecycle and foreground follow, v9i | PASS: 60.06304754 seconds actually backgrounded at 2×, 119.81546485 source seconds advanced, clock error −0.31063023 source seconds; prepared handoff 0.064928208 wall seconds; peak RSS 24,838,144 bytes; run `52B5042E-2D67-4E38-B52E-FEF098857A80`. |
| Delayed fallback controls, production backends shared with v9i/v9j | PASS: pause, stop, timeout, and replacement-failure cases; run `0F3BA08E-3C24-4936-81E0-5EEAAB44DE2C` in the `backend-v9h` harness. |
| Actual system interruption at 1×, v9i | PASS: OS notifications observed without synthetic posting, reader backgrounded and engine retained; interruption 3.411909792 seconds, zero paused-clock drift across 35 samples, resume 0.221998542 seconds after end, then 0.371519274 source seconds advanced; run `6DC5CA43-219C-4558-A981-B1E59CC75246`. |
| Ordinary database migration/visible paused restore, v9j | PASS: comparison with the schema-0 backup confirmed that the migrated schema-2 database retained the one legacy row and all chapter/fragment/resource/cue/text-anchor values, with zero audio-offset change. After a real Settings-to-reader roundtrip, page index 1 `[1122,2764)` contained saved text anchor 1302; audio remained paused at cue 0/source time 0, follow enabled, resume mode reading. Observer run `BCAA7D9C-52FE-49F0-B3B8-64DB4E267FB5`. |
| Final device cleanup | PASS: two fixture EPUBs and the temporary validation harness removed; original 1,235,991,820-byte EPUB and its modification time unchanged, original application versions retained. Reader left on the original book, paused, with the optional observation session active. |
| Physical rotation, headphone controls, VoiceOver | **Pending observed manual session.** Programmatic bounds/actions do not close these gates. |

The reader workflows cover different reading/listening chapters across reopening,
foreground automatic chapter following after audio readiness, continued narration
after layout, and the retained manual anchor. Four added v9j checks cover the
same-chapter legacy paused restore, its foreground/cue callbacks, and explicit
Follow without restarting audio. The helper's foreground invocation is explicitly
programmatic; the ordinary restore gate separately checks a real app roundtrip.

Separate `foregroundFollow` receipts passed in the same processes after both
background measurements. The player revealed Chapter 2, cue index 12
(`chapter-2.xhtml-s12`), page index 1 containing that cue. The engine revealed
Chapter 3, cue index 97 (`chapter-3.xhtml-s97`), page index 7 containing that cue,
active and paused after the measurement. Each original audio result remained
successful and unchanged. End-to-end source/wall-clock differences include
chapter handoffs; they are not isolated measurements of sample-clock drift.

The real-interruption receipt pairs with probe run
`C65D13D1-2423-4C78-AE05-39B099BD589A`, which activated and deactivated a separate
nonmixing audio session. That actual OS recovery was tested at 1× with TimePitch
bypassed. Variable-rate interruption recovery remains covered by the explicitly
synthetic cases in the current speed suite.

Large unprepared chapter jumps can still take several seconds, especially with
AVAudioPlayer. The v9j P0 test immediately seeks near the end of just-opened Chapter 2
and reaches the large Chapter 3: observed handoff was 2.021924 seconds on the engine
(prepared) and 8.932321 seconds on the player (unprepared). This functional test
has no transition-performance gate; sustained prefetched continuity is evaluated
separately by the unchanged endurance clock gate.

The current speed suite covers steady rates on both backends, live changes,
backward seeking, pause/resume, synthetic interruption recovery, and active
1.75× format fallback. An interrupted seek with autoplay disabled cancels resume;
one with autoplay enabled resumes when permitted. Both backend cases passed.
Engine post-TimePitch output passed the 440/660 Hz pitch checks at every tested
steady rate; the AVAudioPlayer pitch limitation stated above still applies.

| Requested rate | Engine source seconds / wall second | Player source seconds / wall second |
|---|---:|---:|
| 0.5× | 0.499483862 | 0.498824392 |
| 1× | 0.999162214 | 0.996451276 |
| 1.5× | 1.499032991 | 1.500008672 |
| 2× | 1.999898380 | 2.001172008 |

These are observed short-run clock slopes, not long-term drift estimates.
An earlier harness run, `F8C01CED-02B2-4765-8A70-D05FC3B69923`, independently
compared 5,292,000 source PCM frames/channel exactly over 120 seconds, including
20.904 seconds observed in background. Its production engine source is unchanged,
but its original IPA was rebuilt and the original binary hash was not retained;
that limits its binary provenance and it is not a measurement of the final IPA.

The v9g 600-second, 2× development baseline failed the clock gate: run
`C7FE08F1-BC6F-42A5-9DD8-910B968582C1` ended 2.834864 source seconds behind,
with a 0.995749-second prepared handoff and no reported engine underrun/fallback.
Synchronous follow layout delayed the queued successor's audio start. The v9i
render deferral removes that dependency, and the accepted rerun passed the same
two-second source-clock limit without relaxing the gate.

The ordinary v9i launch had already migrated the database correctly, but its
paused cue callback moved the visible page away from the saved reading anchor.
The v9j correction preserves that page; the final comparison uses the original
schema-0 backup and the current schema-2 database. The failed visible-restore
receipt remains in the evidence record alongside the successful rerun.

The [0.8 milestone](MILESTONE-0.8.md) retains earlier full-book, content, background,
and actual-interruption evidence. Those receipts do not certify every 0.9 binary.

## Reproduction and manual observation

`--verify-native-p0` uses the isolated `native-p0-test.sqlite` database and writes
fresh `native-p0-reader-{progress,result}.plist` reports. Repeat with
`--audio-player-fallback` for the compatibility backend. `--verify-native-speed`
runs generated-tone measurements and recovery cases; its diagnostic assets are
separate from publication audio. `--verify-native-endurance` accepts bounded
`--endurance-seconds=` and `--endurance-rate=` settings for longer background runs.
After measurement completes, foregrounding the same process can append a separate
`foregroundFollow` receipt for the live cue/page; it preserves the original audio
result and clock measurements.

`--observe-native-hardware` records rotation transitions, audio-route events,
remote commands, and accessibility actions in `native-hardware-observation.plist`.
It never declares a manual-test PASS. A remote command event cannot identify its
headphone versus Control Center origin, and an accessibility handler invocation
does not prove a VoiceOver gesture or correct speech; an observer must supply
that context. Ordinary reading does not enable this diagnostic observer.

## Build receipt

| Build | IPA bytes | SHA-256 | Evidence provenance |
|---|---:|---|---|
| Current reader v9j | 641,229 | `d6fe1b5db21ced5312a3f3c4f744d50a21339fd3a82c75c93603e973a9d33075` | Installed reader; paused restore correction and current host acceptance gates above. |
| Audio-validation reader v9i | 638,780 | `c1a5693b54dbf06d3433181be246005035f67098ce323ce95cf6d8a68438c157` | Speed, extended background/foreground, and actual OS-interruption measurements above. |
| Validation harness `backend-v9h` | 2,323,890 | `7cc708d1f9eaf49a3287152dec656622796e1fa35bb9befd0815e1c92afc5b0d` | Passing delayed-fallback controls with the same production backend sources. |

Only `main.m` and `RBP0ReaderValidation.m` changed between v9i and v9j: automatic
cue scrolling now respects paused reading-resume intent, with four host regression
checks. The renderer, playback backends, speed validator, and background handoff
deferral are unchanged. The v9i speed, player background lifecycle, 600-second
engine endurance, and actual 1× OS-interruption receipts retain that exact build
attribution; they are not reruns of v9j. Current host/content and ordinary restore
checks cover the final correction. Test database resets remain isolated from
ordinary reading positions.
Source commit: the commit containing this milestone; exact source hashes are in
[tests/evidence/0.9-device-results.json](tests/evidence/0.9-device-results.json).
Full legacy Minstrel parity, broader format compatibility, and the P1–P3 product
features remain separate work; see the exact backlog in [ROADMAP.md](ROADMAP.md).
