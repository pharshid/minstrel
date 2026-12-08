# Native reader roadmap

Priority order and effort labels preserve the user's backlog. They are planning
categories, not delivery commitments or measured completion percentages. See
[MILESTONE-0.9.md](MILESTONE-0.9.md) for behavior, evidence, and validation gates.

## Requested backlog

| Priority | Work | Relative effort |
|---|---|---|
| P0 | Pitch-preserving playback speed, 0.5–2×, for both backends | Medium |
| P0 | Tap-text-to-play, seek slider and visible skip controls | Medium |
| P0 | Independent reading and listening positions; resume and follow modes | Medium |
| P0 | Extended endurance, physical rotation, headphone controls and VoiceOver testing | Medium |
| P1 | Metadata catalog, covers, sorting, recent books and progress indicators | Medium |
| P1 | Per-book appearance, margins, brightness, orientation lock and fullscreen | Medium |
| P1 | Sleep timer and automatic rewind | Small |
| P1 | Wider EPUB/SMIL compatibility and visual fidelity | Large |
| P2 | Bookmarks, dictionary, text search, notes and permanent highlights | Large |
| P2 | Standalone M4B/MP3 playback and audiobook mode | Medium–large |
| P3 | Fixed-layout EPUB, CBZ and ABZ | Large |
| P3 | Storyteller/OPDS integration and progress synchronization | Large |

## Current P0 scope

Speed and native playback/position controls are implemented. Displayed and
listening chapters and anchors are independent and persist across reopening.
The installed v9j host includes a narrow paused reading-resume correction. Both
backend workflows passed 35 host, 16 storage/model, and 19 controls/hit-testing
checks, including automatic-follow handoff and same-chapter legacy restoration.
The full current content fixture also passed.

The 11-case speed/recovery/fallback suite passed on v9i, whose production audio
backends are unchanged in v9j.
A 600-second, 2× development baseline exposed a follow-layout delay at audio chapter
boundaries. The v9i host now defers automatic layout until audio is ready and
postpones it during background playback. The player's 60-second, 2× background
lifecycle and subsequent live-cue foreground restoration passed. The engine's
600-second, 2× endurance and foreground restoration also passed, with
−0.820867119 source seconds of error under the unchanged ±2.0-second gate.
Actual system-interruption recovery passed at 1×; variable-rate recovery uses
synthetic interruption cases. Ordinary schema 0→2 database migration preserved
the legacy fields, and the original reading anchor stayed visible after a real
app roundtrip with audio paused. Final cleanup retained the original publication
and application versions.
Physical rotation, identified headphone controls, and VoiceOver speech/gestures
remain open; the observer records evidence without assigning a pass.

## Follow-on work

P1 expands catalog, reading controls, sleep behavior, and EPUB/SMIL compatibility.
Current filename discovery and global appearance settings provide only a subset.

P2 adds durable annotations, search/dictionary workflows, and standalone audio.
Current EPUB media overlays and temporary selection do not provide those features.

P3 adds formats and network/library synchronization to the offline native core.
Each item needs its own behavior specification and compatibility evidence;
current results apply to the exercised publications, formats, and control paths.
