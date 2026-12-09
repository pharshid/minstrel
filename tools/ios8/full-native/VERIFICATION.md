# Full-native release verification

- [ ] From the repository root, run `python3 tools/ios8/full-native/tests/run-host.py`. Require all ten native C suites and the offline OPDS Python suite to pass. The C suites cover listening policy, SMIL, source search, package structure, persistent bookmark/annotation SQL, rendered-find bounds, audiobook time bounds, catalog fields, native OPDS policy and atomic publication, and comic ordering/image limits. Use Python 3.7+, a host C99 compiler, and host libxml2 and SQLite development headers and libraries. The runner uses local pkg-config metadata when available. For nonstandard installations set `CC`, `CPPFLAGS`, `CFLAGS`, or `LDFLAGS`. `SQLITE_FLAGS` can supply both the SQLite include path and link flags. A compiler, linker, or test failure stops the run before packaging.
- [ ] Add `--build /path/to/dedicated-output` to build the ARMv7 IPA after testing. Use a dedicated output directory because the builder replaces its stage. Supply existing local checkouts of DTCoreText 1.6.27 and DTFoundation 1.7.5 with `--refs DIR`, if outside the builder's default location. The builder checks their revisions and cleanliness. Use `--sdk`, `--toolchain`, and `--signer` for alternative local tool paths.
- [ ] For reproducibility, add `--repro` to compare every object and both signed and unsigned IPAs across two fresh staging paths. Record the commit and candidate IPA SHA-256.

## Physical acceptance on iPad mini 1 (iPad2,6), iOS 8.4.1

Record the candidate hash, device, OS, fixture, run ID and observed outcome for each gate. Prior results and outstanding checks are recorded in the [0.13 device report](MILESTONE-0.13-DEVICE.md).

- [ ] Cold launch and reopen a real book. Check paused position and appearance across process restart and a second device reboot. Verify brightness through background and foreground transitions.
- [ ] Use touch to search, follow a repeated match, add a bookmark and return to it after relaunch. Physically rotate the iPad and check the visible anchor in both orientations. Exercise VoiceOver speech and gestures.
- [ ] Run sustained synchronized playback across chapter boundaries, lock and unlock, use physical accessory controls, and interrupt and resume playback. Record audible discontinuities and position drift.
- [ ] Inspect representative pages across the book for clipped text, missing images and incorrect highlighting. Retain fresh reports and manual observations with the candidate.
