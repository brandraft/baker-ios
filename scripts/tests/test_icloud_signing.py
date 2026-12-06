import copy
from datetime import datetime, timezone
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("signing", Path(__file__).parents[1] / "check-icloud-signing.py")
signing = importlib.util.module_from_spec(spec)
spec.loader.exec_module(signing)


class ICloudSigningTests(unittest.TestCase):
    def setUp(self):
        self.info = {"CFBundleIdentifier": "example.diary", "NSUbiquitousContainers": {
            "iCloud.example.diary": {"NSUbiquitousContainerIsDocumentScopePublic": True,
                                    "NSUbiquitousContainerSupportedFolderLevels": "Any"}}}
        self.entitlements = {"application-identifier": "TEAM.example.diary",
                             "com.apple.developer.icloud-container-identifiers": ["iCloud.example.diary"],
                             "com.apple.developer.ubiquity-container-identifiers": ["iCloud.example.diary"],
                             "com.apple.developer.icloud-services": ["CloudDocuments"]}
        self.profile = {"Entitlements": copy.deepcopy(self.entitlements),
                        "ExpirationDate": datetime(2030, 1, 1)}
        self.now = datetime(2026, 10, 16, tzinfo=timezone.utc)

    def errors(self):
        return signing.validate(self.info, self.entitlements, self.profile, self.now)

    def test_matching_distribution_export_passes(self):
        self.assertEqual(self.errors(), [])

    def test_profile_wildcard_icloud_services_passes_and_app_wildcard_rejected(self):
        self.profile["Entitlements"]["com.apple.developer.icloud-services"] = "*"
        self.assertEqual(self.errors(), [])
        self.entitlements["com.apple.developer.icloud-services"] = "*"
        self.assertTrue(any("App does not authorize CloudDocuments" in error for error in self.errors()))

    def test_profile_without_icloud_rejects_delivery(self):
        self.profile["Entitlements"] = {"application-identifier": "TEAM.example.diary"}
        self.assertEqual(len(self.errors()), 3)

    def test_wrong_container_in_signed_app_is_rejected(self):
        self.entitlements["com.apple.developer.ubiquity-container-identifiers"] = ["iCloud.other"]
        self.assertTrue(any("App does not authorize" in error for error in self.errors()))

    def test_profile_for_another_app_is_rejected(self):
        self.profile["Entitlements"]["application-identifier"] = "TEAM.other"
        self.assertTrue(any("application identifier" in error for error in self.errors()))

    def test_debug_signing_and_expired_profile_are_rejected(self):
        self.entitlements["get-task-allow"] = True
        self.profile["ExpirationDate"] = datetime(2020, 1, 1)
        self.assertTrue(any("debugging" in error for error in self.errors()))
        self.assertTrue(any("expired" in error for error in self.errors()))

    def test_unresolved_bundle_and_hidden_files_container_are_rejected(self):
        self.info["CFBundleIdentifier"] = "$(PRODUCT_BUNDLE_IDENTIFIER)"
        self.assertTrue(self.errors())
        self.info["CFBundleIdentifier"] = "example.diary"
        self.info["NSUbiquitousContainers"] = {}
        self.assertTrue(any("visible in Files" in error for error in self.errors()))


if __name__ == "__main__":
    unittest.main()
