"""Offline dependency wiring checks for the ASS-3131 mobile Lite branch.

These execute the real Podspec and dependency updaters. They do not establish
package availability, binary compatibility, or device smoke-test success.
"""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
NATIVE = "4.6.4.2.LITE"
IRIS_IOS = "4.6.4.2-build.1"


def run(*args, cwd):
    return subprocess.run(args, cwd=cwd, text=True, capture_output=True, check=True)


def podspec_dependencies(root):
    # Evaluate the real Ruby control flow with a minimal recording DSL. No
    # CocoaPods dependency resolution or network operation is simulated here.
    script = r'''
require 'json'
module Pod
  class Spec
    attr_reader :dependencies, :properties
    def initialize
      @dependencies = []
      @properties = {}
    end
    def self.new
      result = allocate
      result.send(:initialize)
      yield result
      puts JSON.generate({dependencies: result.dependencies, properties: result.properties})
      result
    end
    def dependency(*args)
      @dependencies << args
    end
    def method_missing(name, *args)
      @properties[name.to_s.delete_suffix('=')] = args
    end
  end
end
load './agora_rtc_engine.podspec'
'''
    output = run("ruby", "-e", script, cwd=root / "ios").stdout
    return json.loads(output.strip().splitlines()[-1])


class LiteDependencySelection(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="ass3131-lite-")
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        for relative in (
            "ios/agora_rtc_engine.podspec",
            "ios/agora_rtc_engine/Package.swift",
            "android/build.gradle",
            "pubspec.yaml",
            "ci/run_update_deps.sh",
            "ci/update_spm_deps.mjs",
        ):
            target = self.root / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / relative, target)

    def update(self, platform, **values):
        item = dict(platform=platform, iris_cocoapods=[], cocoapods=[],
                    iris_maven=[], maven=[], cdn=[], iris_cdn=[])
        item.update(values)
        run("bash", "ci/run_update_deps.sh", json.dumps([item]), cwd=self.root)

    def test_production_podspec_uses_lite_without_full_cdn_fallback(self):
        spec = podspec_dependencies(self.root)
        self.assertEqual(spec["dependencies"], [
            ["Flutter"], ["AgoraIrisRTC_iOS", IRIS_IOS],
            ["AgoraRtcEngine_Special_iOS", NATIVE],
        ])
        self.assertNotIn("prepare_command", spec["properties"])
        self.assertNotIn("weak_frameworks", spec["properties"])

    def test_local_development_uses_vendored_native_without_full_pod(self):
        (self.root / "ios/.plugin_dev").touch()
        spec = podspec_dependencies(self.root)
        self.assertEqual(spec["dependencies"], [["Flutter"]])
        self.assertIn("vendored_frameworks", spec["properties"])

    def test_native_pod_updater_changes_evaluated_dependency(self):
        self.update("iOS", cocoapods=["pod 'AgoraRtcEngine_Special_iOS', '4.6.4.3.LITE'"])
        dependencies = podspec_dependencies(self.root)["dependencies"]
        self.assertIn(["AgoraRtcEngine_Special_iOS", "4.6.4.3.LITE"], dependencies)
        self.assertIn(["AgoraIrisRTC_iOS", IRIS_IOS], dependencies)
        self.assertNotIn(["AgoraRtcEngine_Special_iOS", NATIVE], dependencies)

    def test_iris_pod_updater_preserves_native_selection(self):
        self.update("iOS", iris_cocoapods=["pod 'AgoraIrisRTC_iOS', '4.6.4.2-build.2'"])
        dependencies = podspec_dependencies(self.root)["dependencies"]
        self.assertIn(["AgoraIrisRTC_iOS", "4.6.4.2-build.2"], dependencies)
        self.assertIn(["AgoraRtcEngine_Special_iOS", NATIVE], dependencies)

    def test_android_updater_keeps_only_requested_lite_native(self):
        self.update("Android", maven=[f"implementation 'io.agora.rtc:agora-special-full:{NATIVE}'"])
        source = (self.root / "android/build.gradle").read_text()
        self.assertIn(f"api 'io.agora.rtc:agora-special-full:{NATIVE}'", source)
        self.assertNotIn(":full-sdk:", source)
        self.assertNotIn(":full-screen-sharing:", source)
        self.assertIn("api 'io.agora.rtc:iris-rtc:4.6.4-build.4'", source)

    def test_spm_updater_keeps_lite_repository_and_product(self):
        content = "github:git@github.com:AgoraIO/AgoraLite_iOS.git | tag:4.6.4-lite.2 | products:RtcBasic"
        manifest = self.root / "ios/agora_rtc_engine/Package.swift"
        run("node", "ci/update_spm_deps.mjs", "--dependencies-content", content, cwd=self.root)
        source = manifest.read_text()
        self.assertIn('AgoraLite_iOS.git", exact: "4.6.4-lite.2"', source)
        self.assertEqual(source.count('.product('), 1)
        self.assertIn('.product(name: "RtcBasic", package: "AgoraLite_iOS")', source)
        self.assertNotIn("AgoraRtcEngine_iOS", source)
        self.assertIn("AgoraIrisRTC_iOS-4.6.4.2-build.1.zip", source)

    def test_native_updater_is_idempotent(self):
        values = dict(cocoapods=[f"pod 'AgoraRtcEngine_Special_iOS', '{NATIVE}'"])
        self.update("iOS", **values)
        first = (self.root / "ios/agora_rtc_engine.podspec").read_bytes()
        self.update("iOS", **values)
        self.assertEqual(first, (self.root / "ios/agora_rtc_engine.podspec").read_bytes())

    def test_demo_declares_agora_and_public_pod_sources(self):
        source = (ROOT / "example/ios/Podfile").read_text()
        self.assertIn("source 'https://download.agora.io/cocoapods/'", source)
        self.assertIn("source 'https://cdn.cocoapods.org/'", source)


if __name__ == "__main__":
    unittest.main()
