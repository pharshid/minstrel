# Minstrel Text 0.35 - Libron reading typography

Libron v0.33 standard TrueType faces (regular, bold, italic and bold italic) are bundled unchanged, verified by digest, registered via UIAppFonts and selected using exact PostScript names. The SIL OFL 1.1 copyright/license is retained in the app. See [font provenance](fonts/libron/README.md).

The new reading defaults for the 768 x 1024 non-Retina iPad mini are Libron, 22 pt, 1.1x line height, 56 pt side margins and 20 pt vertical margins. The existing landscape width cap of 760 pt and the 44-point navigation gutters remain. Existing font options are retained. The preview, selectable text, table values and caption view use the same registered family; caption-specific minimum sizing and bold accessibility remain. Text and cue offsets stay unchanged because the reader applies Libron faces after the existing HTML parsing/normalization stage. Bold/italic runs retain their corresponding faces. The default profile is estimated to provide about 60 Latin characters per line in portrait; actual wrapping varies by content.

New books use the default profile; saved complete pre-0.35 default typography tuples migrate to it, retaining theme and other display settings. Customized typography stays unchanged. Saved 0.35 preferences have a profile-version marker so deliberately selecting the old Georgia profile does not trigger migration on subsequent reads. Existing reading locations, annotation offsets, audiobook clocks and SQLite schema are not changed by the font migration.

The initial candidate passed appearance and reader checks but failed one position-storage assertion expecting the exact older preference dictionary. The revised validation checks the new marker, legacy-default migration and preservation of an explicitly saved old Georgia profile. No product rendering change was made in that correction. The first failure is retained privately. The original host run was blocked by the missing host SQLite headers; locally extracted matching development headers enabled the complete host suite without changing the app build environment.

## Final device acceptance and deployment

| Gate | Result |
| --- | --- |
| Host checks | 14/14 passed after supplying local host SQLite headers |
| Reproducibility | 159 objects and signed/unsigned IPAs matched |
| Appearance | 38/38; real font faces, rendered regular/italic/bold, picker/preview, migration and custom settings |
| Reader UI | 119/119, including selection/annotation and continuous/paged reflow |
| Playback controls and storage | 38/38 and 42/42 on each P0 run |
| Focused playback | Engine listening 20/20 and P0 35/35; player listening 17/17 and P0 35/35; actual 10.893 s and 11.049 s background transitions in the same process |
| Ordinary app | In-place 0.34 to 0.35; 40,960-byte DB byte-identical immediately after installation, all three saved positions and all stored rows except update timestamps retained through two paused launches (3.280 and 2.643 s) and cleanup. |

The target iPad screenshot of the default profile was visually inspected. The currently open ordinary book's body pixels remained identical to its prior screenshot: its existing saved appearance was not overridden. Use Aa to apply Libron and the new sizes to a customized book; the new default profile applies to books without customized typography. Direct inspection of the ordinary preferences was unavailable, so no claim is made about that book's precise saved font name. Both isolated test bundles are absent. Fresh physical landscape/VoiceOver, extended playback/catalog and hardware endurance were not repeated.

Ordinary signed IPA SHA-256: `3bf47672d3750c0379c11f15df74a12c8815eea30b074e3c2cd8a3c9dd832422`. Validation signed IPA SHA-256: `4132e3400236c61e8b71f501b6d7b70add98fd0e4a5e25841571276101b69a28`. Executables match. See [sanitized device results](tests/evidence/0.35-device-results.json).
