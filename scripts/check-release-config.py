"""Fail before signing when production advertising still uses sample IDs."""

import plistlib
import re
import sys
from pathlib import Path


def validate(app_id, rewarded_id, interstitial_id):
    errors = []
    for name, value, separator in [
        ("AdMob app", app_id, "~"),
        ("Rewarded ad unit", rewarded_id, "/"),
        ("Interstitial ad unit", interstitial_id, "/"),
    ]:
        if not re.fullmatch(rf"ca-app-pub-\d{{16}}{re.escape(separator)}\d{{10}}", value or ""):
            errors.append(f"{name}: production identifier is missing or malformed")
        elif value.startswith("ca-app-pub-3940256099942544"):
            errors.append(f"{name}: Google sample identifier is not production configuration")
    if rewarded_id and rewarded_id == interstitial_id:
        errors.append("Rewarded and interstitial ad units must be distinct")
    if errors:
        raise ValueError("\n".join(errors))


def main():
    root = Path(__file__).resolve().parent.parent
    with (root / "ios/App/App/Info.plist").open("rb") as file:
        app_id = plistlib.load(file).get("GADApplicationIdentifier", "")
    source = (root / "ios/App/App/Game/AdsManager.swift").read_text(encoding="utf-8")
    production = source.split("#else", 1)[1].split("#endif", 1)[0]
    identifiers = dict(re.findall(r'static let (\w+) = "([^"]+)"', production))
    try:
        validate(app_id, identifiers.get("rewardedAdUnitID", ""),
                 identifiers.get("interstitialAdUnitID", ""))
    except ValueError as error:
        print(f"RELEASE BLOCKED: {error}", file=sys.stderr)
        return 2
    print("PASS: production ad identifier format and sample-ID checks; dashboard/consent verification still required")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
