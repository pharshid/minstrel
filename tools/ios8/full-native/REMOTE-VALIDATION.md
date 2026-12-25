# Running Minstrel Checks over USB

**Minstrel Checks 0.40, build 42** supports USB launch, serial test runs and report collection on a paired iPad running iOS 6.1.3. If developer launch is unavailable, open Checks by hand and use foreground mode.

The test app has its own identifier, `local.dev.minstreltext.validation`. The ordinary Minstrel Text reader has no test mailbox. Use the same revision of the host scripts, [suite list](tests/minstrel-suites.json) and installed test build.

## Prepare the host

Run the examples in one Bash session from `tools/ios8/full-native`. Use a private output directory outside the checkout and substitute your own paths and 40-character iPad UDID. Keep the iPad unlocked, connected over USB and already paired with this host. The scripts do not pair devices.

```bash
umask 077
OUT=/path/to/new/private-run
UDID=replace_with_paired_ipad_udid
mkdir -p "$OUT"
python3 -m venv "$OUT/venv"
source "$OUT/venv/bin/activate"
python3 -m pip install 'pymobiledevice3==11.71.0'
checks=(python3 -B tests/minstrel.py --udid "$UDID" --output "$OUT/runs")
"${checks[@]}" device status
```

Use a current Python 3 interpreter and a host with USB multiplexing support. On Windows, if Apple’s system pairing fails for a connected iOS 6.1.3 device, the tools ask pymobiledevice3 to validate the existing Windows user pairing for that same USB identifier. The test tools do not create or replace pairings. Run one command at a time. Only the main CLI can omit `--udid` when exactly one USB device is connected.

For Wi-Fi checks through the Windows Mobile Hotspot gateway, connect the paired iPad directly to that hotspot. The gateway asks the Windows tethering API for the current client matching the paired iPad's recorded Wi-Fi identity on each new connection. A repeater or downstream access point is not an equivalent client identity. If the lookup returns no paired address, inspect the current tethering client list and reconnect the iPad directly. Do not pin a remembered IP, disable the paired-client check or change the trusted HTTPS gateway.

## Install the isolated build

Follow the [native build instructions](SOURCE-PACKAGE.md) for the ARMv7 toolchain, Apple SDK, signer and pinned dependencies. Use a device configured to accept these development packages. Use separate build directories because both reader and test builds replace the staging directory and produce `MinstrelText.ipa`.

```bash
python3 -B build.py --ios6 --validation-bundle --build "$OUT/checks"
IPA="$OUT/checks/MinstrelText.ipa"
CHECKS_SHA=$(sha256sum "$IPA" | cut -d ' ' -f1)
"${checks[@]}" device install "$IPA" --sha256 "$CHECKS_SHA"
"${checks[@]}" device status
```

For a supplied IPA, use its trusted build digest. The installer checks the package identity, version, architecture and bundled R1 fixtures. It accepts a new installation, an upgrade from Checks 0.37 (37), 0.37.1 (38), 0.38 (39), 0.39 (40) or 0.39.1 (41), or a reinstall of 0.40 (42). It rejects mismatched version and build pairs. Before upgrading, it copies the validation app's Documents folder to the host. This backup excludes app preferences, private databases and caches.

## Launch and run one check

On iOS 6.1.3, `--backend auto` selects the classic launcher. Supply the verified Apple 6.1 DeviceSupport image and its adjacent signature when developer services need mounting. The host checks both files against the known pair. It does not download the image. When the services are already active, use `developer=()` in place of the first two lines.

```bash
DDI=/path/to/DeviceSupport/6.1/DeveloperDiskImage.dmg
developer=(--image "$DDI" --signature "$DDI.signature")
"${checks[@]}" "${developer[@]}" device launch
"${checks[@]}" "${developer[@]}" test reliability
```

`reliability` uses the embedded R1 corpus. A live session is reused. For a new process, the host requires two advances of the same session’s heartbeat and saves a launch log.

**Without developer services**, tap Minstrel Checks and leave it at **Ready for USB tests**. Set the following option for subsequent commands. This skips cold checks and requires the runner to be active.

```bash
developer=(--foreground-only)
"${checks[@]}" "${developer[@]}" test reliability
```

A Home Screen launch enters USB mode when `Documents/validation-mode.txt` is absent. Move any saved legacy mode file to the host using File Sharing and restart Checks. The CLI’s `--minstrel-remote` app launch selects USB mode even with that file present. A suspended app cannot read new requests until it returns to the foreground.

On iOS 8, omit `--ios6` when building. The automatic launcher selects DVT. Use the corresponding DeviceSupport pair and have `ideviceimagemounter` on PATH if mounting through the CLI. The explicit `--backend idevicedebug` option requires that executable. An iOS 6 run cannot certify AVAudioEngine behavior on iOS 8.

## Transfer the synthetic books

The candidate ZIP includes the complete, verified `tests/fixtures` directory. Pass that directory to `device fixtures` to skip generation. To regenerate, use an empty output directory and install `ffmpeg` with AAC and libmp3lame support, plus `ffprobe`. Keep Checks idle while transferring.

```bash
python3 -B tests/prepare-device-fixtures.py "$OUT/fixtures"
"${checks[@]}" device fixtures "$OUT/fixtures"
"${checks[@]}" "${developer[@]}" test reader catalog-synthetic appearance smil
```

The timed EPUB must reproduce an exact synthetic sync edition, down to ZIP entry times. Generation stops on a digest mismatch. If an encoder version changes the tone, pass `--reuse-fallback /path/to/Minstrel-background-fallback-fixture.epub` with the supplied fixture. The generator verifies the pinned input digest.

The transfer checks sizes, hashes and recognized fixture contents. It uses only the 31 top-level data files listed in `manifest.json` under `documents`. It skips identical files and backs up Documents before replacing recognized fixtures. Leave the intentionally damaged archives intact. The optional `R1/` folder is for [manual tests](R1-FIXTURES.md).

`catalog-synthetic` checks the generated book's metadata, cover and 145 sections, including 137 timed sections. The separate `catalog` gate requires the original Moby Dick edition. Its absence is reported as `unavailable`. Synthetic coverage cannot certify the original edition.

On the dev iPad, the original reference can be temporarily staged in the validation app’s private `Library/Application Support/MinstrelCatalogReference-v1/MobyDick.epub` folder. This is separate from the normal reader. Checks verifies the pinned 1,235,991,820-byte file by SHA-256 on a worker and checks the file identity again after the test. The complete verification read is timed separately from the catalog scan. Use a fresh directory, preserve an ownership receipt and remove only the verified temporary copy after the run. The ordinary reader and the synthetic fixture transfer do not provide this reference.

## Run process-restart checks

Run each pair in order. Checks acknowledges a cold request, exits while idle and leaves the same request queued. The host launches a new process and verifies a new session before accepting that request's report. Keep the same installed build and fixture files between the two runs.

```bash
"${checks[@]}" "${developer[@]}" test storage-write storage-restore cache-repair
"${checks[@]}" "${developer[@]}" test \
  audiobook-mp3-seed audiobook-mp3-restore \
  audiobook-m4b-seed audiobook-m4b-restore \
  audiobook-abz-seed audiobook-abz-restore
```

The storage sequence warms the cache for the stylesheet recovery check. Each audiobook seed stores a paused position and rate. Its matching restore checks the saved state in another process. A failure in a seed or write step invalidates the dependent result.

## Exercise real background playback

Build the optional **Checks Timer** companion. Keep the new receipt file private until removal. Installation refuses to replace an existing timer.

```bash
python3 -B tests/background/build.py --build "$OUT/companion"
TIMER_IPA="$OUT/companion/MinstrelReturner.ipa"
TIMER_SHA=$(sha256sum "$TIMER_IPA" | cut -d ' ' -f1)
RECEIPT="$OUT/companion/receipt.json"
python3 -B tests/background/companion.py install --udid "$UDID" \
  --ipa "$TIMER_IPA" --sha256 "$TIMER_SHA" --receipt "$RECEIPT"

"${checks[@]}" "${developer[@]}" test --with-background \
  listening-background lifecycle endurance \
  audiobook-mp3-background audiobook-m4b-background \
  audiobook-abz-background audiobook-handoff-background
```

Leave both apps alone during each switch. Checks waits for a new validator run ID and the correct `readyForBackground` phase. It then opens the timer with a fixed duration. The timer brings Checks back through `minstrel371-checks://resume`. The callback scheme stays compatible with the 0.37.1 protocol. The return URL cannot select a suite. Validation uses actual iOS lifecycle notifications, elapsed time and playback state.

| Suite | Timer duration | What the validator measures |
| --- | ---: | --- |
| Listening | 8 seconds | The sleep timer pauses audio before the app returns. |
| Lifecycle | 65 seconds | At least 60 seconds of background playback across a chapter boundary. |
| Endurance | 185 seconds | At least 180 seconds of background playback across chapters. |
| Standalone audio and handoff | 65 seconds | At least 60 seconds of playback and continuity after return in the same process. |

Switching away from Checks Timer early cancels its callback. A suspended Checks process cannot bring itself back. If the countdown or return fails, reopen Checks, retain the failed run and restart the test app before retrying.

## Capture screens for visual review

System screenshots are opt-in. The 12 `preview-*` suites and `library-observation` are the only capture targets. Use a test device with notifications hidden. A screenshot records the visible screen and can include banners.

```bash
"${checks[@]}" "${developer[@]}" test --with-observations \
  preview-page preview-selection preview-captions library-observation
```

The host checks the request, suite and advancing foreground session around each capture. Inspect `screen.png` or `screen.tiff` for legibility, control placement, clipping and contrast. A screenshot or a partial preview cannot certify the full `reader` suite. VoiceOver speech, gestures, hardware buttons and real interruptions still need hands-on checks.

## Run the full plan and inspect evidence

Keep Checks Timer installed for the full plan. Use `all` alone in place of individual names. Drop either opt-in switch to skip that group.

```bash
"${checks[@]}" "${developer[@]}" test --with-background --with-observations all
"${checks[@]}" device reports
```

Each command prints a new private run directory under `$OUT/runs`. Start with `summary.json` in the test run. Each executed suite has a request UUID and its own folder. The host checks the version, suite, request ID, process session, expected filename, length and SHA-256 of each completed report. Inspect `result.json`, `status.json` and `report.plist` for the underlying assertions. For `text`, the initial playback report must also match the completed audit's run ID. The CLI stops on a transport or protocol error, so an interrupted summary may be partial.

For `preview-page-last` on iPad2,6 with iOS 6.1.3, the runner also checks the visible text of the final paragraph. On the recognized landscape TIFF, `lastPageInk` records two bands of text. Missing or partial text fails the check and keeps the screenshot for diagnosis. A complete image remains `captured` until reviewed. Other image layouts are marked `unassessed` and need visual review.

| Exit code | Interpretation |
| --- | --- |
| 0 | All selected automated checks passed. |
| 1 | At least one check failed or a command or protocol error occurred. |
| 2 | At least one check was `unavailable`, `not_run` or `captured` for visual review. Invalid CLI syntax also returns 2. |

Expect exit 2 from `test all` even when every eligible automatic check passes. The plan includes manual, unsupported and external gates. The live Storyteller server gates require an external test environment. `storyteller-network` only records local Wi-Fi IPv4 information and makes no server request.

## Optional Wi-Fi checks on dev

Use only the separate Minstrel Checks 0.40 app. Each launch requires the paired development iPad on iOS 6.1.3, the mounted matching developer image and an unused report path in a private directory. These checks run separately from the mailbox and automatic suite. Start with Checks closed and run one at a time. After saving its report, the standalone test briefly displays the result and exits so iOS 6 can deliver fresh arguments on the next launch. Run the separate network measurements before starting the long-lived USB mailbox.

1. For the synthetic transfer, run `python3 -B tests/online-fixture.py prepare Minstrel-reference-fixture.epub benchmark-0391.epub`. This accepts only the pinned synthetic source and creates an 84,094,247-byte file. Place it in the native Windows Storyteller deployment’s `scratch` folder. The developer-only Windows helper is kept with the server, outside the app package.
2. In the native Windows deployment run `python.exe -u -B ops/benchmark-0391.py`. The temporary paired hotspot listener on port 18445 accepts only this test file. Once ready, run `python3 -B tests/online-fixture.py run first.plist` from the native reader source. The helper stops on Enter or after two minutes. Check the first and primed render times, all three connection rates, selected width, total rate, retry count, stream digest and independent disk verification.
3. Restart the helper with `--drop` and use a new report filename. Require one injected disconnect, at least one client retry, resumed bytes in the affected 4 MiB slice and a successful final digest. The server deliberately ends the request one MiB into the slice beginning at 44 MiB. Compare server offsets with client results to identify replayed bytes. A fully successful transfer without an injected fault cannot establish recovery.
4. For a read-only connectivity check, run `python3 -B tests/online-fixture.py health health.plist`. Checks contacts the dev server over Wi-Fi and requires a healthy HTTP 200 response with the iPad’s existing system trust. This step requires no sign-in and saves only the outcome, status and response size.
5. For a live, read-only check, use `python3 -B tests/online-fixture.py live live.plist`. Complete the temporary device authorization yourself in Storyteller on dev. Keep any code private. Checks requests the signed catalog, requires the unique pinned Moby Dick read-along, measures a cold and a primed open, loads the title illustration and checks two adjacent chapters. It silently prepares both narration tracks, verifies cached forward and back navigation and removes its temporary publication caches. Compare `preparedForwardSeconds` and `preparedBackSeconds` with `adjacentChapterSeconds` and `backRenderSeconds`. The latter pair measures independent renders to check the text and cue mappings. These worker timings exclude UIKit page layout and screen drawing. It uses a bounded two-track test, separate from the reader’s automatic prefetch policy. Neither a full download nor a shared position update is requested. The host accepts only fresh, allowlisted measurements and test outcomes.

### Online cache acceptance

The automatic reader suite includes the isolated online publication fixture.
Require onlineAdaptiveReadRanges, onlineMaterializedCacheBudget,
onlineAudioCachePreservesActiveAndCurrent and
onlineMemoryPressureCancelsQueuedWarmup to be true. These checks cover
measured 1/2/3-lane range selection, ordered exact-byte writes, bounded
chapter/artwork materialization, active audio preservation and cancellation
of queued speculative work. They use synthetic .invalid publications and
do not contact Storyteller or modify a user's saved positions. They do not
replace actual OS low-memory, long background/foreground, full cache
saturation or live-book performance tests.

### Privacy

Requests travel over the paired USB connection through the validation app's shared Documents folder. The app accepts bundled suite names and starts no network listener. The host's `device reports` command copies the **entire validation Documents folder**, including prior reports, fixture books and any manually added files. Keep reports, screenshots, IP addresses, installation receipts, backups and logs private. Export only reviewed, sanitized summaries. Report copies remain on the device until cleaned up.

## Remove the timer

After the final background run, remove the companion using the same receipt, iPad and package digest. This command targets only `local.dev.minstreltext.validation.returner`.

```bash
python3 -B tests/background/companion.py remove --udid "$UDID" \
  --sha256 "$TIMER_SHA" --receipt "$RECEIPT"
```

## Troubleshooting

| Symptom | Next check |
| --- | --- |
| No matching iPad | Check the cable, pairing, unlocked screen and selected UDID. Use `device status` before retrying. |
| Missing developer service or launch failure | Check the exact DeviceSupport image pair and the run's launch log. If mounting reports an existing staging file, resolve the other transfer first. Use `--foreground-only` for a manually opened app. |
| No advancing heartbeat | Return to Checks and check for a crash or a legacy mode file. During a timer test, allow the full countdown. If the process stopped, save current reports and start a fresh run. |
| Busy, blocked or queued request | Wait for the active job to finish. A timeout or failed teardown requires a fresh Checks process. Close Checks from the app switcher, relaunch it and inspect status before submitting another request. Avoid overwriting a queued request. |
| Missing fixture or unknown collision | Check the matching generator and manifest. Save the validation Documents folder, investigate the conflicting file and transfer the generated set again while idle. |
| Timer unavailable or receipt mismatch | Check that the matching timer is installed on this device. Retain the original receipt and IPA digest. Removal refuses a different installation. |
