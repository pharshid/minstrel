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

## Remaining signing prerequisite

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
and exact artifact digests. Persistent authentication is not yet fixed.
