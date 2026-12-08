import importlib.util
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("release_config", Path(__file__).with_name("check-release-config.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class AdConfigurationTests(unittest.TestCase):
    def test_each_placeholder_is_rejected(self):
        for values in [("", "", ""), ("TODO", "TODO", "TODO"),
                       ("ca-app-pub-XXXXXXXXXXXXXXXX~0000000000", "x", "y")]:
            with self.assertRaises(ValueError):
                module.validate(*values)

    def test_sample_identifiers_are_rejected(self):
        with self.assertRaisesRegex(ValueError, "sample"):
            module.validate("ca-app-pub-3940256099942544~3347511713",
                            "ca-app-pub-3940256099942544/1712485313",
                            "ca-app-pub-3940256099942544/4411468910")

    def test_distinct_non_sample_formats_pass_without_claiming_dashboard_access(self):
        module.validate("ca-app-pub-1234567890123456~1234567890",
                        "ca-app-pub-1234567890123456/1111111111",
                        "ca-app-pub-1234567890123456/2222222222")

    def test_duplicate_units_are_rejected(self):
        with self.assertRaisesRegex(ValueError, "distinct"):
            module.validate("ca-app-pub-1234567890123456~1234567890",
                            "ca-app-pub-1234567890123456/1111111111",
                            "ca-app-pub-1234567890123456/1111111111")


if __name__ == "__main__":
    unittest.main()
