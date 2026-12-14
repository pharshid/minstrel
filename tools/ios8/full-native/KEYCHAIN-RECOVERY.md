# Keychain diagnosis and recovery — iOS 6.1.3

## Evidence

On the isolated Minstrel Checks bundle, the actual device returned -25308 on
read and add of fresh random generic-password records, with default,
WhenUnlocked, WhenUnlockedThisDeviceOnly and AfterFirstUnlockThisDeviceOnly
accessibility. The app was active on the main thread and protected data was
available. A disposable NSFileProtectionComplete file was successfully
written, read and removed. This excludes an ordinary locked-screen condition
or the particular accessibility choice as the likely cause; it does not
prove that every aspect of the device keybag is healthy.

The current ldid pseudo-signed executable has no embedded application
identifier or keychain access-group entitlements. In the isolated reader
suite the paired USB system log relay supplied 24 Security-service lines,
14 matching missing-entitlement markers and 14 matching SecItem. These
are filtered marker counts during the test, not individual call/PID
correlation; no raw system logs or account data are retained. The iOS 6
legacy provisioning inventory succeeded and returned zero installed
profiles. No matching profile was located in the existing development
packages or usual host profile directories.

The original API uses a default access group and retains
kSecAttrAccessibleWhenUnlockedThisDeviceOnly. The retry does not change
this policy or save credentials in preferences/files. A retry reads the
selected origin's record; a missing record or the same approved account
permits another explicit save attempt. Unavailable, malformed or
different-account records do not permit retry to overwrite them. Temporary
login remains available. The four retry decision checks passed on device.

## Verified alternative for the current jailbroken iPad

The 14 December 2026 experiment reused the exact tested unsigned Checks
archive. The only modified member was its executable. The existing ldid
tool and installation path accepted a locally generated, stable app
identity with two entitlements: its exact application identifier and its
own single matching Keychain group. No Apple profile, new Cydia package,
system security change, wildcard, or other application's access group
was used.

The physical reader suite passed with Keychain available. Missing items
returned -25300, add/read/update/delete succeeded, all four disposable
accessibility probes passed, and the original device-only session policy
and origin isolation remained intact. The new isolated cold seed/restore
suites verified a synthetic session across distinct process IDs and
mailbox sessions; the restore deleted the record, confirmed item-not-found
and removed the non-secret marker. See
[local Keychain evidence](tests/evidence/0.40-local-keychain.json).

For this specific local deployment, opt in to the stable private identity
with the builder's `--ios6 --local-keychain` flag. The normal builder
remains unchanged unless that flag is selected. Reader and Checks have
distinct exact app groups. Preserve the local namespace across upgrades;
do not change it or reuse it for another application. The local identifier
is not an Apple-issued development identity. Use the authorized Apple
signing path below for other environments.

The physical cold tests are `keychain-seed keychain-restore` in the
isolated USB runner. Run them together on the same Checks installation.
They intentionally require working Keychain storage; a session-only
configuration does not pass persistent authentication.

## Apple signing alternative (not required on the verified device)

Apple documents that the application identifier supplies the default
Keychain access group. Obtain a genuine, unexpired development provisioning
profile covering the exact existing validation bundle ID
local.dev.minstreltext.validation and this physical device, and a matching
authorized development signing identity usable with a signing toolchain
that supports the iOS 6/ARMv7 target. Preserve the ordinary reader bundle
ID local.dev.minstreltext. Neither a fabricated prefix nor an arbitrary
access group nor a pseudo-signature is proof of authorized signing.

The builder already emits MinstrelText-unsigned.ipa for proper external
signing. Use the authorized signing identity and profile in a compatible
Apple code-signing environment. Verify the signed executable's embedded
entitlements against the profile and bundle identifier, and verify
the actual install before testing. Do not copy private keys into the repo,
logs or release archive. Do not replace the ordinary reader while testing.

### Authorized signing handoff

The isolated unsigned IPA from the tested Keychain-retry candidate is
`minstrel-040-checks-keychain-retry/MinstrelText-unsigned.ipa`,
SHA-256 `05cd4e679e8a39d6463af14274b0232a0e0b420df12fe3fd5dfafe4f4a2130c7`.
The ordinary reader and unverified adaptive-cache changes are not part of this
experiment.

1. In Apple's Certificates, Identifiers & Profiles, register the actual iPad
   and the existing Checks bundle ID. Create an iOS App Development profile
   selecting that App ID, device, and a valid development certificate.
   Install the corresponding development signing identity in a compatible Mac
   signing keychain. Use a genuine profile downloaded directly from Apple.
2. Keep the profile and device-ID file local and private. Use the certificate's
   fingerprint as the identity selector; do not export or share its private key.
3. On the Mac signing environment, run the prepared helper (Python 3.8+):

   ```sh
   python3 -B tests/keychain_signing.py \
     --ipa /path/to/MinstrelText-unsigned.ipa \
     --sha256 05cd4e679e8a39d6463af14274b0232a0e0b420df12fe3fd5dfafe4f4a2130c7 \
     --profile /private/path/MinstrelChecks.mobileprovision \
     --identity YOUR_DEVELOPMENT_CERTIFICATE_SHA1 \
     --device-id-file /private/path/ipad-device-id.txt \
     --output /private/path/MinstrelChecks-signed.ipa
   ```

The helper rejects a different bundle, pre-signed binary, mismatched digest,
invalid date/device/certificate, distribution profile, and unauthorized
Keychain group. It derives the exact application identifier from the supplied
profile (not the Team ID), grants only the Checks app's own group, and asks
Apple's codesign to sign using the installed matching identity. It checks
the resulting signature against an Apple-anchor requirement, embedded
entitlements, actual signing certificate, and original embedded profile.
It never installs anything. The resulting signed IPA includes the profile
and its device identifiers; treat it as private, not a public release.

Offline policy and unsigned-payload checks passed on dev. No Apple signing
identity or profile is available here, and the macOS signing stage has not
been executed. Decoding the profile and verifying a host signature are not
proof that the profile or modern certificate chain is compatible with iOS
6.1.3. A compatible legacy signing environment and a physical installation
are still necessary. Do not retry with invented entitlements or weakened
security if device installation rejects the package. If the upgrade of
Checks is rejected for its prior application identifier, stop and review
the isolated container/backup before considering replacement; never apply
this procedure to the ordinary reader.

Apple instructions:
- https://developer.apple.com/help/account/devices/register-a-single-device/
- https://developer.apple.com/help/account/provisioning-profiles/create-a-development-provisioning-profile/
- https://developer.apple.com/library/archive/technotes/tn2415/
- https://developer.apple.com/documentation/technotes/tn3161-inside-code-signing-certificates/

Required isolated acceptance: item-not-found before add; successful
add/read/update/delete, matching device-only accessibility; successful
readback after a fresh process; correct origin/account isolation and
sign-out; no weakening of the existing TLS or credential policy. If
correctly provisioned signing still fails, investigate Security service
and keybag state without deleting existing Keychain data. A reboot or
other device-wide intervention requires separate safety review; no such
intervention was performed.

References:
- https://developer.apple.com/documentation/security/sharing-access-to-keychain-items-among-a-collection-of-apps
- https://developer.apple.com/documentation/security/errsecmissingentitlement
- https://developer.apple.com/documentation/security/restricting-keychain-item-accessibility
- https://libimobiledevice.org/docs/libimobiledevice/latest/misagent_8h_a3969a3d55aa44f19540b9d6753b2ad2c.html

See tests/evidence/0.40-keychain-diagnosis.json for sanitized acceptance
and exact artifact digests. The original unsigned diagnostic failed; the local iPad solution is recorded above.

### Ordinary reader deployment

The separate local reader candidate was installed in place after a fresh six-file backup and host restore rehearsal; the complete prelaunch comparison passed. Normal startup rendered the existing book with no audio-session activation attempts. A complete final postlaunch snapshot and specific review confirmed only the relocated saved book path; both databases and other preferences were preserved. See [ordinary update evidence](tests/evidence/0.40-local-keychain-reader-update.json). The user must approve a real Storyteller sign-in and explicitly choose Remember this iPad to exercise real-account persistence. No credentials were collected during testing.
