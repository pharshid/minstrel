# R1 reliability fixtures

The corpus contains eight synthetic books. The offline checks exercise the shared C inspector and validate the test data. The iPad checks exercise the native archive, catalog and reader paths. Keep a separate result for each.

## Generate and check on the host

Run from the repository root. The generator needs only Python 3. The tests also need a C99 compiler and libxml2 development files, using the same flags as [the host runner](tests/run-host.py).

```sh
tests=tools/ios8/full-native/tests
fixtures=$(mktemp -d)
python3 -B "$tests/make-reliability-fixtures.py" "$fixtures/books"
CFLAGS='-O2 -Wall -Wextra -Werror' python3 -B "$tests/test-reliability-fixtures.py"
```

The generator requires a new or empty destination. It writes the EPUBs, an OPDS 2 feed named `catalog.json` with relative acquisition links, and `expected.json` with SHA-256 digests and expected package and reader outcomes. The test regenerates the data twice in temporary directories, compares bytes and verifies the feed, XML, spine, anchors and CRCs. The [C probe](tests/reliability-inspect.c) inspects the actual container and package bytes. An additional in-memory check removes a referenced member from the available names. The probe handles simple sibling filenames in this corpus. Real archive path handling runs in the iPad tests.

## Expected results

Each filename has the form `Minstrel-R1-<case>.epub`. Transfer admission checks the container, package and referenced member names. Full extraction can still fail when reading an individual chapter.

| Case | Header verdict | Expected behavior |
|---|---|---|
| single | Supported | EPUB 2 with one long chapter and a Halfway NCX destination. Opening at the beginning leaves the book unfinished. |
| unequal | Supported | EPUB 3 with four introductory paragraphs, a 60-paragraph supplement and 96 final paragraphs. Exclude the supplement from reading progress. |
| multiple | Needs inspection | OPDS declines the unverified download. A local copy offers the primary and alternate package, mapped passages and a repeated non-linear occurrence in the workspace. |
| package-fxl | Supported | Use the workspace to open the cover, an asymmetric right-to-left spread, a positioned XHTML heading and a two-color SVG. The reflowable renderer declines this package. |
| spine-fxl | Supported | Open a mixed-layout publication in the workspace. Its second page has a fixed viewport. |
| encryption | Unsupported | Reject the encryption declaration. The fixture contains no protected media. |
| dangling-id | Corrupt | Report a missing manifest ID for the spine reference. |
| late-crc | Supported | Admission can pass. The final stored member `Book/last.xhtml` fails CRC during extraction. The previous good cache must remain reusable. |

## Run on a test iPad

1. Build the [isolated validation bundle](SOURCE-PACKAGE.md) with `--validation-bundle`. Install on an authorized device under `local.dev.minstreltext.validation`. Keep the ordinary reader and its library intact.
2. Launch the validation bundle with `--verify-native-reliability`. For iOS 6.1.3, build with `--ios6`. From 0.37.1 onward, use [the USB tool](REMOTE-VALIDATION.md) with `test reliability` for one run or repeat it with a new request ID. The generated fixtures are bundled. On an iPad without developer launch services, tap Minstrel Checks once and use `--foreground-only`.
3. Wait for the result. With a paired USB connection and the Python environment containing pymobiledevice3, export the fresh report from Documents.

```sh
python3 -B "$tests/export-device-report.py" \
    --bundle local.dev.minstreltext.validation \
    --output "$fixtures/reports" --expect-mode reliability \
    native-reliability-result.plist
```

Require a new run ID, a completion timestamp after launch, `ok=true` and passing component checks. Keep the candidate digest, fixture manifest, device model, OS and report together. A successful export alone establishes only that the report was read.

### Manual reading and acquisition

Copy the eight EPUBs into the top level of the validation app's Documents folder. Launch with the explicit argument `--interactive-reading` to open the interactive reader. With no arguments or mode file, Minstrel Checks now waits for USB requests. On iOS 6.1.3, save the single line `interactive-reading` in the validation app’s Documents/validation-mode.txt and start a fresh process. To restore the bundled checks, replace that line with `verify-native-reliability` and relaunch. Only the classic validation app reads this file.

- Open **R1 single**, check the Library, then use **Contents → Halfway**. Verify that progress increases but stays below 100%. Change text size, rotate and relaunch. Check that the selected passage remains visible.
- In **R1 unequal**, navigate to **Last** through Contents. Allow the reader to measure the text while idle. Reopen Library. The start of Last should be near 4%, subject to layout and headings. During measurement only a section indicator is expected. Visit **Supplement** and confirm the last linear reading place still determines the percentage.
- Advance to the end of the last linear chapter and use **More → Mark as finished**. Check for completion after reopening. Repeat with continuous reading enabled. Use a separate narrated book for the independent listening test from [the verification guide](VERIFICATION.md).
- Check the local compatibility explanations against the table. Try the corrupt final chapter after a valid book and reopen the valid book. Confirm no partial publication becomes the active cache.
- For a transfer test, serve only the generated books directory from an authorized test catalog host. Open **Library → Sources → Online catalogs → Open catalog** and enter the feed URL ending in `catalog.json`. Check the expected outcomes above and verify that rejection leaves local originals intact.
