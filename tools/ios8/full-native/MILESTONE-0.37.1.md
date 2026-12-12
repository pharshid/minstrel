# Minstrel Text 0.37.1 · build 38

Development candidate for ARMv7 iPads. The [USB guide](REMOTE-VALIDATION.md) covers setup, command examples and report collection. The [results file](tests/evidence/0.37.1-results.json) records the package digests and per-suite outcomes.

The 59-entry plan produced **35 automated passes, 13 reviewed captures, one unavailable reference edition and ten checks not run on the final package**. No executed automated check remained failed after the reader fixture correction. The host verified 52 reports across ten processes, including earlier attempts and repeats. The device run remains partial.

## Two ways to start a check

* On a paired iOS 6.1.3 iPad with the matching Apple developer services, the host launches Minstrel Checks, detaches and requires a live heartbeat. The iOS 8 path uses DVT. Developer images and pairing records stay outside the source and candidate archives.
* With Checks open, the host can submit repeated requests through File Sharing. The signed suite list supplies the arguments and output names. Each request carries a lowercase UUID, app version and suite name. The app claims one request at a time in the foreground and keeps a private record of consumed IDs. The host verifies the request, process session, file name, byte count and SHA-256 before reading the result.

The regular reader omits the mailbox, background test driver, URL callback, R1 corpus and test manifest. Only the isolated validation app was upgraded. Its Documents directory was backed up before each upgrade. No ordinary reader installation or library migration was attempted.

## iOS 6 changes

* The staged SDK link description uses Foundation for the legacy URL constants. The app uses the system trust configuration.
* Classic captions retain Unicode text and switch their text and title alignment between Latin and Persian. Visible page paragraphs are registered as accessibility elements on iOS 6. Only the custom narration action needs the later system API.
* Brightness ownership tracks the requested level while the screen settles. Display tests check application, restoration and reapplication on separate timer turns. Modal tests wait for presentation before cancellation or dismissal.
* Tests follow separate reading and listening positions, finish plain EPUB navigation on the display callback, and isolate comic resume state. Audiobook checks require independently observed position and speed in a new process. The classic validation bundle can flush the current app preference domain if a general defaults synchronization fails.

## Verification on the original iPad mini

The attached iPad2,6 ran iOS 6.1.3 (10B329). The installed validation IPA matched SHA-256 `6440135d87ecdf7c6945f69df606ccb68bb854667ada8b49f1c3f8b9cca57f83`. This was a development installation on a device already configured to accept the package.

* The synthetic book contained 145 chapters, 137 timed chapters and 1,752 cues. The native audit matched every cue. Playback and prepared playback passed across five audio resource transitions.
* All nine cold checks passed, covering storage, restore, cache repair and three separate audiobook save and restore pairs. MP3, M4B and ABZ restored the paused position near eight seconds at 1.25×.
* All seven background checks passed with a real app switch. Audio crossed chapters and advanced 59.78 seconds over 60.02 seconds and 179.88 seconds over 180.03 seconds. Standalone MP3, M4B, ABZ and audiobook handoff returned to the original process. The temporary countdown app was removed and removal verified.
* The first reader run rejected the generated timed EPUB's edition hash. Its ZIP timestamps differed from the original synthetic fixture. The generator now restores the original timestamps and checks the full digest. All member bytes were identical. The corrected edition passed the reader suite, including 27 captions assertions and the offline sync checks.
* The host command reached its runtime limit during the three-minute test. The app completed independently. The host verified the saved result after reconnecting and ran the remaining groups in smaller batches.

## Repeat runs and visual review

Two successive foreground-only requests completed in the same process with different IDs. Checks rejected a repeated ID, an unlisted test and a request for another version. The first report's digest was unchanged and Checks returned to idle. The timer installation was temporary. The iPad's USB attachment was returned to Windows after the run. The signed Apple developer image remains mounted until restart.

The host captured 13 system screenshots during matching foreground sessions. Visual review covered the library, first, middle and last pages, continuous section boundary, selection and highlight, footnote, image, table detail, appearance settings, day and night controls and captions. The captures revealed three follow-up items.

* The first page joins several inline table labels and values without spacing. The table detail view separates each field and row.
* The adjustment buttons on the appearance sheet have very faint symbols.
* Night mode leaves light rectangles behind the book title and playback times. The text has poor contrast.

Keep these as visual findings even where the automated geometry and behavior checks passed. Screenshots, raw reports and device identifiers stay out of the archive.

## Limits

The original narrated Moby Dick edition was absent. Its catalog gate is unavailable. The synthetic catalog ran separately. The local interface diagnostic passed during preflight. Automatic approval review declined its repeat on the final package. No live Storyteller server operations were performed. Three server modes need a separate environment. Four engine-specific modes require iOS 8. Interactive reading, physical controls, interruptions, rotation and VoiceOver speech still require hands-on evaluation. The iOS 8 build was checked on the host only.

## Host verification

All 16 native C suites, two OPDS tests, six reliability corpus and guide tests, the SQLite recovery test and 60 USB-tooling tests passed. The host suite also passed under AddressSanitizer and UndefinedBehaviorSanitizer. Clang reported a string concatenation warning for the existing split UTF-8 test literal. The sanitizer build allowed that warning. The normal host build used warnings as errors.

Separate clean builds matched every object and both signed and unsigned archives. The iOS 6 reader and Checks builds compared 167 and 169 objects. The iOS 8 builds compared 164 and 166. The packaging check verified deployment targets, bundle IDs, version numbers, embedded resources and isolation of the test code.
