"""Private, device-local Keychain namespace for the verified iOS 6 target.

Not an Apple developer identity; opt in only for this existing local
development deployment. The exact app identity is kept stable across builds.
"""
LOCAL_PREFIX = "D4CB584E87"
BUNDLES = ("local.dev.minstreltext", "local.dev.minstreltext.validation")


def local_keychain_entitlements(bundle):
    if bundle not in BUNDLES:
        raise ValueError("Local Keychain signing is restricted to the two Minstrel bundles")
    identifier = LOCAL_PREFIX + "." + bundle
    return {"application-identifier": identifier, "keychain-access-groups": [identifier]}
