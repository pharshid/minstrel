# Milestone 0.13 — cumulative device acceptance and durable book identity

The installed cumulative candidate is reading-v13-identity (0.13).
Target: iPad mini 1, iPad2,6, iOS 8.4.1.

## Connection recovery and 0.11 regression

A normal device restart recovered the previously unresponsive developer
service. The existing iOS 8.4 developer disk image was remounted.
On reading-v11-reflow, the full native content suite and all 28
appearance assertions passed. The former exact-anchor viewport
regression is resolved in programmatic portrait/landscape bounds tests.
The cumulative 0.13 candidate also passed the full content suite.

## Durable publication identity

After reboot, the data volume's st_dev changed although the same
source inode, size and nanosecond mtime remained. The previous
reading key included st_dev and an ordinary launch created a second
initial-position record instead of finding the original. The old
record remained intact.

RBStableBookKey removes the boot-dependent device field from the
persistent reader identity, retaining the existing publication prefix,
inode, size and mtime. The archive/cache fingerprint remains unchanged.
This is a local-file identity, not a content hash or portable cross-device
identifier. Replacement files and identity collisions remain limitations.

SQLite user_version 3 migration retains every legacy row. It copies
the newest matching legacy snapshot into a missing canonical key,
without changing its timestamp or coordinates; an existing canonical
record takes precedence. Per-book appearance migration copies agreeing
legacy preferences when the canonical preference is absent. Conflicting
old preferences are retained, not silently merged.

For this device, the newer legacy alias was known to be an unintended
initial-position record created during the post-reboot launch. Its
verified pre-reboot backup contained the actual saved anchor. A recovery
database was prepared from the live database, retaining both legacy
rows and adding the original record under the canonical key. Integrity
and exact row comparisons passed before writing. Device readback matched
the recovered database byte for byte. Isolated tests did not modify it.
Both subsequent ordinary launches retained all original position fields
(excluding the independently updated activity timestamp). Raw user DB
backups remain in the build evidence directory, not the repository.

Seven additional model/storage assertions cover mount changes, migration
selection, legacy retention, replacement identity, catalog visibility and
timestamp, canonical precedence on reopening, and appearance migration.
They passed within the 23-check model suite on both playback backends.
A second actual reboot after the fix has not been performed.

## Cumulative hardware results

- AVAudioEngine P0: 35 reader assertions, 23 position/model assertions
  and 21 controls/hit-testing assertions passed.
- AVAudioPlayer P0: the same three groups passed.
- Native SMIL fixture suite: 20/20 passed. Omitted clip ends resolved
  to 1.0 seconds on both synthetic sources; the explicit 1.25-second
  end was clamped to 1.0 second on the already probed source. Two
  unique probes read 18,293 bytes total. Invalid/missing declarations
  and beyond-EOF begins were rejected. Warm index reopening needed
  zero duration probes; probe directories were cleaned.
- Engine listening policy: 17/17 passed. Two-second timer at 2x:
  2.2002 elapsed seconds, 4.2725 source seconds. Observed rewind
  10.0 source seconds. Actual background countdown: 7.9489 seconds
  away, 3.1115 source seconds advanced, stopped before return.
- Compatibility player listening policy: 17/17 passed. Two-second
  timer at 2x: 2.3007 elapsed seconds, 4.4469 source seconds.
  Observed rewind 9.7954 source seconds. Actual background countdown:
  10.0554 seconds away, 3.0147 source seconds advanced, stopped
  before return. Both suites passed seek-cancellation and section-end
  stop/resume checks. Audio tests were muted.
- Native content fixture: full suite passed, including repeated
  exact-anchor reflow, native text selection, image geometry, table
  and note bounds, timed-to-untimed transition and accessible
  paragraph controls.
- Device-exported format-4 index: independent comparison to original
  EPUB verified 145 spine sections (137 timed, 8 untimed), all 10,181
  ordered cues and 293 resource digests. Compared to format 3, 130
  of 20,362 clock attributes differ by at most 1.7763568394002505e-15
  source seconds; no rounded frame differences at 44.1 or 48 kHz.
- Normal original-book cold launch after fixture/cache changes:
  10.0573 seconds. Separate warm process launch: 3.2751 seconds,
  structure/index/audio cache hits, 106/106 chapter cue matches,
  engine selected, no autoplay. All recovered position fields retained.

The seven uploaded fixture EPUBs were removed. The original book still
has 1,235,991,820 bytes. Final reported free storage: 5,272,698,880 bytes.
The iPad is left in a normal paused reader session. No unrelated reader
apps or user books were removed.

## Evidence and remaining gates

Build directory:
    ~/tools/minstrel-ios8-build/audit/full-native/reading-v13-identity/

IPA SHA256:
    e761c55479bb20f8d5a9235975f55f1c768049d519cbb008cddcae51639d197a

Machine-readable evidence:
    tests/evidence/0.13-device-results.json

The earlier 0.13 host-only candidate record is retained as historical
evidence. The new hardware reports supersede its pending-install status.
Long-duration playback endurance and book-wide visual rendering were
not rerun in this acceptance session. Actual second reboot with the new
identity, cross-process appearance restore and real background brightness
lifecycle remain open. Physical rotation, accessory controls, touch
delivery and VoiceOver speech/gestures remain manual acceptance tasks.
Wider EPUB/SMIL and visual compatibility is only partially implemented.
