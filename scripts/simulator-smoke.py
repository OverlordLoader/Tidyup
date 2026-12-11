"""Build the existing game and capture a real iOS Simulator startup.

No signing material, Apple upload, purchases, or deployment is used. The .app
artifact runs on a compatible Mac simulator, not on an iPhone or Windows.
"""
import json
import os
import plistlib
import struct
import subprocess
import sys
import time
from pathlib import Path

OUTPUT = Path("simulator-output")


def run(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT)


def png_dimensions(path):
    """Width/height from a PNG IHDR chunk (no image library needed)."""
    with path.open("rb") as file:
        header = file.read(33)
    if header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
        raise RuntimeError(f"Not a PNG file: {path}")
    width, height = struct.unpack(">II", header[16:24])
    return width, height


def main():
    OUTPUT.mkdir(exist_ok=True)
    proof = {"status": "started", "scope": "native compile, simulator startup and bounded XCTest journeys",
             "signing": False, "purchases_tested": False, "full_playtest": False,
             "revision": os.environ.get("GITHUB_SHA", "local")}
    device_id = None
    try:
        proof["xcode"] = run("xcodebuild", "-version").strip()
        with (OUTPUT / "build.log").open("w") as log:
            subprocess.run([
                "xcodebuild", "-project", "ios/App/App.xcodeproj", "-scheme", "App",
                "-configuration", "Debug", "-sdk", "iphonesimulator",
                "-destination", "generic/platform=iOS Simulator", "-derivedDataPath",
                ".ai/tmp/simulator-build", "-jobs", "2", "CODE_SIGNING_ALLOWED=NO", "build",
            ], stdout=log, stderr=subprocess.STDOUT, check=True, timeout=1000)
        app = Path(".ai/tmp/simulator-build/Build/Products/Debug-iphonesimulator/App.app")
        with (app / "Info.plist").open("rb") as file:
            bundle = plistlib.load(file)["CFBundleIdentifier"]
        if bundle != "app.tidyup.game":
            raise RuntimeError("Unexpected application identity")
        run("ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(app), str(OUTPUT / "Tidyup-Simulator.zip"))
        devices = json.loads(run("xcrun", "simctl", "list", "devices", "available", "--json"))
        candidates = [d for runtime, entries in devices["devices"].items() if "iOS" in runtime
                      for d in entries if d.get("isAvailable") and d["name"].startswith("iPhone")]
        if not candidates:
            raise RuntimeError("No installed iPhone simulator runtime")
        # Landscape lane: the iPhone 16 Pro is the capture device. Prefer a
        # booted one, then a 16 Pro, then any available iPhone.
        candidates.sort(key=lambda d: (d["name"] != "iPhone 16 Pro", d["state"] != "Booted"))
        device = candidates[0]
        device_id = device["udid"]
        if device["state"] != "Booted":
            run("xcrun", "simctl", "boot", device_id)
        run("xcrun", "simctl", "bootstatus", device_id, "-b")
        run("xcrun", "simctl", "install", device_id, str(app))
        # Seed the disposable simulator on its FIRST launch: startup entitlement
        # reconciliation now persists the inventory before XCTest launches again.
        # The UI journey must begin with its documented two-booster fixture.
        proof["launch"] = run("xcrun", "simctl", "launch", device_id, bundle,
                              "--ui-testing", "-tidyup.store.magicPour", "2").strip()
        proof["fixture"] = "fresh simulator, ads disabled, two initial boosters"
        time.sleep(8)
        run("xcrun", "simctl", "io", device_id, "screenshot", str(OUTPUT / "startup.png"))
        # The app locks to landscape and renders landscape, but the
        # simulator device itself stays portrait until a UI test rotates
        # it — so the framebuffer capture is a portrait image holding a
        # sideways landscape render. Re-orient the capture (real pixels,
        # no re-render) so the artifact reads landscape; the UI tests
        # rotate the device for real via XCUIDevice.
        shot_w, shot_h = png_dimensions(OUTPUT / "startup.png")
        rotated = False
        if shot_w <= shot_h:
            run("sips", "-r", "270", str(OUTPUT / "startup.png"))
            shot_w, shot_h = png_dimensions(OUTPUT / "startup.png")
            rotated = True
        if shot_w <= shot_h:
            raise RuntimeError(f"Startup screenshot is portrait ({shot_w}x{shot_h}); landscape lock failed")
        # The tall black pill at the left edge of the full-frame capture
        # is the iPhone 16 Pro DYNAMIC ISLAND: system chrome in the
        # simctl full-device framebuffer capture, not anything the app
        # draws (nothing in ContentView/CabinetHomeView draws a black
        # capsule there; the home-indicator bar at bottom center of the
        # same shot confirms a full-device capture, and the XCTest
        # app.screenshot() crops — app window only — never show it).
        # Crop the island out of the published startup.png: measured
        # from run 48473978344's startup-raw.png, the pill's right edge
        # is x=151 in the 2622px frame, so the old 140px crop left an
        # ~11px sliver; 160px clears it with margin. The cabinet column
        # content starts ~225px in, so the left 160px hold nothing
        # app-drawn. Keep the uncropped frame as startup-raw.png for
        # the record, so the diagnosis stays checkable.
        run("cp", str(OUTPUT / "startup.png"), str(OUTPUT / "startup-raw.png"))
        raw_w, raw_h = png_dimensions(OUTPUT / "startup.png")
        run("sips", "--cropToHeightWidth", str(raw_h), str(raw_w - 160),
            "--cropOffset", "0", "160", str(OUTPUT / "startup.png"))
        shot_w, shot_h = png_dimensions(OUTPUT / "startup.png")
        if (shot_w, shot_h) != (raw_w - 160, raw_h):
            raise RuntimeError(f"Startup crop failed: expected {(raw_w - 160, raw_h)}, got {(shot_w, shot_h)}")
        proof.update(status="startup_captured", bundle_id=bundle, simulator=device["name"],
                     orientation="landscape", startup_pixels=f"{shot_w}x{shot_h}",
                     startup_raw_pixels=f"{raw_w}x{raw_h}",
                     startup_dynamic_island_cropped="left 160px (pill edge measured x=151); raw kept as startup-raw.png",
                     startup_rotated_from_portrait_framebuffer=rotated)
        # 12 UI tests now (restoration before/after captures added
        # Dec 11): green runs take 560-700s of test time and slow
        # runners pushed the suite past the old 940s cap mid-test
        # (runs 48797787781 x2, 10-11 tests passed, no failures).
        subprocess.run([sys.executable, "scripts/test-game-ui.py", "--device", device_id],
                       check=True, timeout=1260)
        proof["ui_flow"] = "passed: cabinet startup (plaque/shelf/doors/Play/sideboard), landscape layout/panel/quest slot/orientation lock, gameplay shelf planks + meniscus, magic/undo/relaunch/win/next/levels, final-level touch targets and installed icon, daily challenge/gift/wheel with once-per-day refusal, C-L landscape screens (home cosmetics, gift one-row, wheel two-column, 8-column level select, two-column stats, daily HUD streak chip) + full-frame panel captures"
        (OUTPUT / "INSTALL.txt").write_text(
            "Requires a Mac with Xcode and a compatible iOS Simulator. Unzip Tidyup-Simulator.zip.\n"
            "Boot an iPhone simulator, then run: xcrun simctl install booted /absolute/path/App.app\n"
            "Launch: xcrun simctl launch booted app.tidyup.game\n"
            "This is NOT an iPhone IPA, TestFlight build, or full gameplay acceptance.\n", encoding="utf-8")
    except Exception as error:
        proof.update(status="failed", error=str(error))
        raise
    finally:
        (OUTPUT / "evidence.json").write_text(json.dumps(proof, indent=2), encoding="utf-8")
        if device_id:
            subprocess.run(["xcrun", "simctl", "shutdown", device_id], check=False, capture_output=True)


if __name__ == "__main__":
    main()
