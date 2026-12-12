# Android migration rehearsal

This is an isolated A1 prototype. The shipping Cordova and native iOS readers do not load these files. The adapter copies reader state into a separate Web Storage record. It does not copy books, import files into Android, or change live app preferences.

## Reproduce the offline checks

From the repository root, run `node --test cordova/migration/test-storage.js`. No package install is needed. The test uses the real [storage definitions](../src_minstrel/www/js/rb.storage.js) and [item writer](../src_minstrel/www/js/rb.app.js) with synthetic data. It covers source immutability, Unicode, duplicate imports, quota failure before commit, interruption after commit, guarded replacement, undo and invalid input.

For the desktop browser smoke test, open [browser-test.html](browser-test.html) in a fresh temporary profile. It refuses to run with nonempty local or session storage. It uses local storage for synthetic source records and session storage as the destination, then removes its test data. From this directory on dev, run the following command to use a disposable profile.

```sh
python3 -B - <<'PY'
import subprocess,tempfile,pathlib
with tempfile.TemporaryDirectory(prefix='minstrel-a1-browser-') as profile:
    r = subprocess.run(['google-chrome','--headless=new','--disable-background-networking','--disable-sync','--disable-gpu','--no-default-browser-check','--no-first-run','--disable-default-apps','--user-data-dir='+profile, '--dump-dom', pathlib.Path('browser-test.html').resolve().as_uri()],text=True,capture_output=True,timeout=30)
    r.check_returncode()
    if '<p id="result">PASS</p>' not in r.stdout:
        raise SystemExit('Browser test did not pass')
    print('Browser storage smoke test passed')
PY
```

All four Node tests and the Chrome smoke test passed on dev on 2026-12-12. Neither test launches an Android WebView or transfers files between installed applications.

## Data contract

The ES5 adapter exports a versioned JSON string containing sorted pairs of storage names and original strings. It selects the source reader's `RB.Storage.Keys` plus `app_library_item_data_<id>` records, including items absent from the current library. It requires a valid `app_library_books_key` dictionary. A missing dictionary can mean the exporter ran under the wrong origin. Stop and inspect the source before retrying. Unknown fields inside records are retained verbatim. Undeclared unrelated keys are excluded.

[Android's librarian](../src_plugins/readbeyond-plugin-librarian/src/android/FormatHandlerAbstractZIP.java#L93) derives IDs from the absolute path. Keep each original ID and [publication record](../src_plugins/readbeyond-plugin-librarian/src/android/Publication.java#L117), including relative and absolute paths. A moved file must be re-associated with the correct item before a subsequent rescan. Do not equate path hashes with edition identity. EPUB stores `assetHref`, `assetAnchor`, `assetMOID`, pagination mode, page and scroll coordinates. CBZ stores `image`. ABZ stores `track` and `seekTo`. Explicit zero values, optional bookmarks, settings and unsupported fields survive the transfer.

## Moving between origins

1. **Export on the old origin.** Keep the original application ID, compatible signing identity, WebView data directory and origin until export is verified. Quiesce writes after saving each open reader's position. Load `legacy-storage.js` in a trusted, app-owned export screen with the original storage definitions. Run this before startup resets, rescans or any change to the WebView scheme or hostname.

   ```js
   var transfer = MinstrelMigration.exportLegacy(window.localStorage, RB.Storage.Keys);
   var preview = MinstrelMigration.inspect(transfer);
   ```

2. **Carry the exact UTF-8 JSON text across.** For an in-place upgrade, the native app can retain the file in its private directory. Otherwise use a user-selected file with Android's document picker on supported versions. The old origin must already be able to export. A separately signed app cannot recover the old app's private storage on its own. Preserve the old installation, export and publication files until final verification. The JSON is plaintext and can include private paths, titles and notes. Do not log, upload or send it to the publication renderer.
3. **Inspect before import.** Use the new shell's app-owned origin and a single writer. Read the selected text as `transfer` and inspect counts, IDs, anchors and file mappings without applying settings. Consider all paths and previous permissions stale until confirmed. The prototype only validates structure. It provides no file picker, source authentication or proof that referenced content still exists.

   ```js
   var migration = MinstrelMigration;
   var target = window.localStorage;
   var incoming = migration.inspect(transfer);
   var prior = migration.current(target); // null if empty
   // First import, or exact retry. A different existing record stops this call.
   migration.importSnapshot(target, transfer);
   if (migration.current(target) !== transfer) { throw new Error('Readback failed'); }
   ```

4. **Replace only after review.** For a deliberate replacement use `migration.importSnapshot(target, transfer, prior)` with the exact previous text the user reviewed. The destination stores the new and previous snapshots together under `minstrel.legacy.v1` in a single `setItem`. If quota is exceeded, retain the original export and leave the prior record intact. An exact retry after a lost acknowledgement makes no write. `migration.rollback(target, transfer)` restores the previous record or removes the first import. It ignores stale requests. The guard does not coordinate concurrent WebViews. Use a single importer and budget space for both JSON strings.
5. **Verify after restart.** Compare `current(target)` with the original text again. Review the parsed `books`, `items` and `settings` before the new reader consumes them. Rebind access to moved books through the user-approved file picker. Map only supported settings. Leave script preferences, obsolete storage paths and unknown fields inert. Confirm EPUB, comic and audio resume on-device. This last conversion and the rollback of any future live-reader changes still require implementation.

## Android readiness on dev

- The original [build guide](../../README.md#developing-the-app) calls for Cordova 5.0.0. [config.xml](../src_minstrel/config.xml) gives `it.readbeyond.minstrel`, version code 30001, minimum API 14 and target 22. [create_minstrel.sh](../create_minstrel.sh) regenerates the project and adds an unpinned Android platform. Reproduce in a separate disposable directory before changing the toolchain.
- Dev has Node 24.17.0, npm 11.13.0, OpenJDK 17, adb 34.0.4 on PATH and desktop Chrome 153. The SDK under `~/android-sdk` contains platform 36, build tools 35 and 36, platform tools and command-line tools. No platform 22 or emulator was found there. `ANDROID_HOME`, `ANDROID_SDK_ROOT` and `JAVA_HOME` were unset. Cordova and Gradle were absent from PATH. Cached Gradle distributions alone do not establish that the historical build works.
- Recheck [Commander, Librarian, Media, MediaRB and Unzipper](../src_minstrel/reinstall_plugins.sh), the [Android intent handler](../src_minstrel/static/android/MainActivity.java) and the project hooks. Verify file permissions, external downloads, audio, pause/resume and process death with a pinned platform. Establish signing continuity and a valid upgrade version code before promising an in-place release.
- The minimum supported WebView remains undecided. Test the oldest proposed and current WebViews on physical phone and tablet, including an old-to-new origin transition, real upgrade and reboot, low storage, file re-association, audio resume, TalkBack and rollback. Frame isolation, measured pagination and the new UI remain separate A1 work.
