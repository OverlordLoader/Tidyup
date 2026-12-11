"""Build a temporary XCTest UI target around the unchanged app project.

Runs only on a disposable iOS Simulator. No signing, uploads or real purchases.
The test target and project live in .ai/tmp; production project files stay intact.
"""

import argparse
import plistlib
import struct
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUTPUT = ROOT / ".ai/tmp/ui-verification"


def prepare_project():
    source = ROOT / "ios/App/App.xcodeproj/project.pbxproj"
    raw = subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", str(source)])
    project = plistlib.loads(raw)
    objects = project["objects"]
    counter = 1

    def add(value):
        nonlocal counter
        identifier = f"AA{counter:022X}"
        counter += 1
        assert identifier not in objects
        objects[identifier] = value
        return identifier

    app_target = next(key for key, value in objects.items()
                      if value.get("isa") == "PBXNativeTarget" and value.get("name") == "App")
    for value in objects.values():
        if value.get("isa") == "PBXGroup" and value.get("path") == "App":
            value["path"] = str(ROOT / "ios/App/App")
            value["sourceTree"] = "<absolute>"
        settings = value.get("buildSettings", {})
        if "INFOPLIST_FILE" in settings:
            settings["INFOPLIST_FILE"] = str(ROOT / "ios/App/App/Info.plist")
    files = []
    for path in [ROOT / "scripts/game-ui-tests.swift",
                 ROOT / "ios/App/App/Game/Models.swift",
                 ROOT / "ios/App/App/Game/LevelGenerator.swift"]:
        reference = add({"isa": "PBXFileReference", "path": str(path),
                         "sourceTree": "<absolute>", "lastKnownFileType": "sourcecode.swift"})
        files.append(add({"isa": "PBXBuildFile", "fileRef": reference}))
    phase = add({"isa": "PBXSourcesBuildPhase", "buildActionMask": "2147483647",
                 "files": files, "runOnlyForDeploymentPostprocessing": "0"})
    configurations = []
    for name in ["Debug", "Release"]:
        configurations.append(add({"isa": "XCBuildConfiguration", "name": name, "buildSettings": {
            "PRODUCT_BUNDLE_IDENTIFIER": "app.tidyup.game.uitests",
            "PRODUCT_NAME": "TidyUpUITests", "GENERATE_INFOPLIST_FILE": "YES",
            "SWIFT_VERSION": "5.0", "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
            "TARGETED_DEVICE_FAMILY": "1", "TEST_TARGET_NAME": "App",
            "CODE_SIGNING_ALLOWED": "NO", "SDKROOT": "iphoneos",
        }}))
    config = add({"isa": "XCConfigurationList", "buildConfigurations": configurations,
                  "defaultConfigurationIsVisible": "0", "defaultConfigurationName": "Debug"})
    product = add({"isa": "PBXFileReference", "path": "TidyUpUITests.xctest",
                   "sourceTree": "BUILT_PRODUCTS_DIR", "explicitFileType": "wrapper.cfbundle"})
    dependency = add({"isa": "PBXTargetDependency", "target": app_target})
    target = add({"isa": "PBXNativeTarget", "name": "TidyUpUITests",
                  "productName": "TidyUpUITests", "productReference": product,
                  "productType": "com.apple.product-type.bundle.ui-testing",
                  "buildConfigurationList": config, "buildPhases": [phase],
                  "buildRules": [], "dependencies": [dependency]})
    objects[project["rootObject"]]["targets"].append(target)
    destination = OUTPUT / "Review.xcodeproj"
    destination.mkdir(parents=True, exist_ok=True)
    (destination / "project.pbxproj").write_bytes(plistlib.dumps(project))
    schemes = destination / "xcshareddata/xcschemes"
    schemes.mkdir(parents=True, exist_ok=True)

    def reference(identifier, name, product_name):
        return (f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{identifier}" '
                f'BuildableName="{product_name}" BlueprintName="{name}" '
                'ReferencedContainer="container:Review.xcodeproj"/>')

    app_reference = reference(app_target, "App", "App.app")
    test_reference = reference(target, "TidyUpUITests", "TidyUpUITests.xctest")
    scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.7">
 <BuildAction parallelizeBuildables="NO" buildImplicitDependencies="YES"><BuildActionEntries>
  <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{app_reference}</BuildActionEntry>
  <BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{test_reference}</BuildActionEntry>
 </BuildActionEntries></BuildAction>
 <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.PosixSpawn" shouldUseLaunchSchemeArgsEnv="YES">
  <Testables><TestableReference skipped="NO">{test_reference}</TestableReference></Testables>
 </TestAction>
</Scheme>'''
    (schemes / "Review.xcscheme").write_text(scheme, encoding="utf-8")
    return destination


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--device", required=True)
    args = parser.parse_args()
    project = prepare_project()
    evidence = ROOT / "simulator-output"
    evidence.mkdir(exist_ok=True)
    with (evidence / "ui-test.log").open("w", encoding="utf-8") as log:
        # check=False on purpose: the attachment export below must run
        # even when tests fail (run 48449546586: the export never ran,
        # so the failing level-select screenshot stayed trapped inside
        # the xcresult and the artifact had no ui-screenshots/). The
        # test failure is re-raised after the export, so the run still
        # fails; an export failure still fails the run too.
        test_result = subprocess.run([
            "xcodebuild", "test", "-project", str(project), "-scheme", "Review",
            "-destination", f"platform=iOS Simulator,id={args.device}",
            "-derivedDataPath", str(OUTPUT / "build"), "-jobs", "2",
            "-parallel-testing-enabled", "NO", "CODE_SIGNING_ALLOWED=NO",
            "-resultBundlePath", str(evidence / "GameFlow.xcresult"),
        ], stdout=log, stderr=subprocess.STDOUT, check=False, timeout=1200)  # 12 tests; slow runners exceeded 900 mid-suite
        subprocess.run([
            "xcrun", "xcresulttool", "export", "attachments",
            "--path", str(evidence / "GameFlow.xcresult"),
            "--output-path", str(evidence / "ui-screenshots"),
        ], stdout=log, stderr=subprocess.STDOUT, check=True, timeout=60)
        rotate_captures_upright(evidence / "ui-screenshots", log)
        if test_result.returncode != 0:
            raise subprocess.CalledProcessError(test_result.returncode, test_result.args)



def rotate_captures_upright(directory, log):
    """XCUIScreen attachments come out as the portrait framebuffer
    (1206x2622) with the landscape app rotated inside it. Evidence
    must be upright landscape or every capture-based review reads
    the board sideways/upside-down (r4 reviews D-G1: the lane's
    hand-rotated "-upright" files were 180 degrees off). Same
    direction simulator-smoke.py proved for simctl captures."""
    for png in sorted(directory.rglob("*.png")):
        try:
            with png.open("rb") as fh:
                header = fh.read(24)
            if len(header) < 24 or header[:8] != b"\x89PNG\r\n\x1a\n":
                continue
            width, height = struct.unpack(">II", header[16:24])
        except OSError:
            continue
        if height > width:
            subprocess.run(["sips", "-r", "270", str(png)],
                           stdout=log, stderr=subprocess.STDOUT, check=False)


if __name__ == "__main__":
    main()
