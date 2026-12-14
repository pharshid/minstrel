#!/usr/bin/env python3
"""Offline authorization checks; no profile is created or device modified."""
import copy
import datetime as dt
import hashlib
import io
import plistlib
import stat
import struct
import zipfile
import unittest

from keychain_signing import BUNDLE, ROOT, expected_entitlements, permits, validate_input
from minstrel_usb import R1


class SigningTests(unittest.TestCase):
    def setUp(self):
        # Synthetic metadata for unit tests only; never passed to a signer.
        self.now = dt.datetime(2026, 12, 14, tzinfo=dt.timezone.utc)
        self.cert = b"synthetic certificate fixture"
        self.device = "1" * 40
        self.fingerprint = hashlib.sha1(self.cert).hexdigest()
        self.prefix = "TESTPREFIX"
        self.exact = self.prefix + "." + BUNDLE
        self.profile = {
            "CreationDate": self.now - dt.timedelta(days=1),
            "ExpirationDate": self.now + dt.timedelta(days=1),
            "ProvisionedDevices": [self.device],
            "ApplicationIdentifierPrefix": [self.prefix],
            "TeamIdentifier": ["TESTTEAM01"],
            "DeveloperCertificates": [self.cert],
            "Entitlements": {
                "application-identifier": self.prefix + ".*",
                "keychain-access-groups": [self.prefix + ".*"],
                "get-task-allow": True,
                "com.apple.developer.team-identifier": "TESTTEAM01",
                "unrelated-capability": True,
            },
        }

    def derive(self, profile=None, device=None, identity=None):
        return expected_entitlements(self.profile if profile is None else profile,
                                     self.device if device is None else device,
                                     self.fingerprint if identity is None else identity, self.now)

    def test_only_exact_private_group_is_requested(self):
        self.assertEqual(self.derive(), {
            "application-identifier": self.exact,
            "keychain-access-groups": [self.exact],
            "get-task-allow": True,
            "com.apple.developer.team-identifier": "TESTTEAM01",
        })

    def test_exact_application_and_group(self):
        self.profile["Entitlements"]["application-identifier"] = self.exact
        self.profile["Entitlements"]["keychain-access-groups"] = [self.exact]
        self.assertEqual(self.derive()["application-identifier"], self.exact)

    def test_prefix_is_not_assumed_to_be_team(self):
        self.assertNotEqual(self.prefix, self.profile["TeamIdentifier"][0])
        self.assertEqual(self.derive()["application-identifier"], self.exact)

    def test_legacy_profile_without_team_entitlement(self):
        del self.profile["Entitlements"]["com.apple.developer.team-identifier"]
        self.assertNotIn("com.apple.developer.team-identifier", self.derive())

    def test_profile_dates(self):
        for key, value in (("CreationDate", self.now + dt.timedelta(seconds=1)),
                           ("ExpirationDate", self.now), ("ExpirationDate", None)):
            p = copy.deepcopy(self.profile)
            p[key] = value
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                self.derive(p)

    def test_refuse_wrong_device_or_certificate(self):
        for kwargs in ({"device": "2" * 40}, {"device": "not-a-device"},
                       {"identity": "2" * 40}, {"identity": "-"}):
            with self.subTest(kwargs=kwargs), self.assertRaises(ValueError):
                self.derive(**kwargs)

    def test_refuse_distribution_or_unrestricted_device_profile(self):
        self.profile["ProvisionsAllDevices"] = True
        with self.assertRaises(ValueError):
            self.derive()
        del self.profile["ProvisionsAllDevices"]
        self.profile["Entitlements"]["get-task-allow"] = False
        with self.assertRaises(ValueError):
            self.derive()

    def test_refuse_wrong_application(self):
        self.profile["Entitlements"]["application-identifier"] = self.prefix + ".local.dev.minstreltext"
        with self.assertRaises(ValueError):
            self.derive()

    def test_refuse_missing_group(self):
        for groups in ([], [self.prefix + ".local.dev.minstreltext"], "*"):
            with self.subTest(groups=groups), self.assertRaises(ValueError):
                self.profile["Entitlements"]["keychain-access-groups"] = groups
                self.derive()

    def test_refuse_mismatched_prefix_and_team(self):
        self.profile["ApplicationIdentifierPrefix"] = ["OTHERID001"]
        with self.assertRaises(ValueError):
            self.derive()
        self.profile["ApplicationIdentifierPrefix"] = [self.prefix]
        self.profile["TeamIdentifier"] = ["OTHERID002"]
        with self.assertRaises(ValueError):
            self.derive()

    def test_pattern_does_not_allow_arbitrary_wildcards(self):
        for invalid in ("*", self.prefix + "*", self.prefix + ".local.*.minstreltext.validation",
                        self.prefix + ".local.dev.minstreltext*"):
            self.assertFalse(permits(invalid, self.exact))
        self.assertTrue(permits(self.prefix + ".*", self.exact))



class LocalIdentityTests(unittest.TestCase):
    def test_disjoint_app_only_groups(self):
        import sys
        from pathlib import Path
        sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
        from local_keychain_identity import BUNDLES, LOCAL_PREFIX, local_keychain_entitlements
        groups=[]
        for bundle in BUNDLES:
            identifier=LOCAL_PREFIX+"."+bundle
            expected={"application-identifier":identifier,"keychain-access-groups":[identifier]}
            self.assertEqual(local_keychain_entitlements(bundle),expected)
            self.assertEqual(local_keychain_entitlements(bundle),expected)
            groups.append(identifier)
        self.assertNotEqual(*groups)
        with self.assertRaises(ValueError):
            local_keychain_entitlements("com.apple.example")


class UnsignedPackageTests(unittest.TestCase):
    def package(self, *, signed=False, bundle=BUNDLE, extra=None, symlink=False, damaged=False):
        info = {
            "CFBundleIdentifier": bundle, "CFBundleVersion": "41",
            "CFBundleShortVersionString": "0.39.1", "CFBundlePackageType": "APPL",
            "CFBundleExecutable": "NativeText", "UIDeviceFamily": [2],
            "UIFileSharingEnabled": True, "MinimumOSVersion": "6.1",
        }
        commands = struct.pack("<IIII", 0x1d if signed else 0x25, 16, 0x60100, 0)
        binary = (struct.pack("<IIIIIII", 0xfeedface, 12, 9, 2, 1, 16, 0) +
                  (commands[:-1] if damaged else commands))
        data = io.BytesIO()
        with zipfile.ZipFile(data, "w") as archive:
            archive.writestr(ROOT + "Info.plist", plistlib.dumps(info))
            archive.writestr(ROOT + "NativeText", binary)
            for case in R1:
                archive.writestr(ROOT + "R1/Minstrel-R1-" + case + ".epub", b"fixture")
            if extra:
                member = zipfile.ZipInfo(ROOT + extra)
                member.external_attr = (stat.S_IFLNK | 0o777) << 16 if symlink else (stat.S_IFREG | 0o644) << 16
                archive.writestr(member, b"fixture")
        return data.getvalue()

    def check_package(self, **kwargs):
        data = self.package(**kwargs)
        validate_input(data, hashlib.sha256(data).hexdigest())

    def test_unsigned_checks_only(self):
        self.check_package()
        for kwargs in ({"signed": True}, {"bundle": "local.dev.minstreltext"},
                       {"extra": "embedded.mobileprovision"}, {"extra": "_CodeSignature/CodeResources"},
                       {"extra": "../bad"}, {"extra": "link", "symlink": True}, {"damaged": True}):
            with self.subTest(kwargs=kwargs), self.assertRaises(ValueError):
                self.check_package(**kwargs)

    def test_digest_required(self):
        data = self.package()
        with self.assertRaises(ValueError):
            validate_input(data, "0" * 64)


if __name__ == "__main__":
    unittest.main(verbosity=2)
