"""Offline orchestration checks; Flutter/CocoaPods/builds are not exercised."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


class IosPublishedPackageSmoke(unittest.TestCase):
    def run_smoke(self, *, omit_podfile=False, build_exit=0):
        with tempfile.TemporaryDirectory(prefix="ios-consumer-sources-") as directory:
            root = Path(directory)
            (root / "ci").mkdir()
            (root / "bin").mkdir()
            script = root / "ci/run_flutter_ios_published_package_smoke_test.sh"
            shutil.copyfile(ROOT / "ci" / script.name, script)
            # Isolate the unrelated tracked-file packaging operation. The actual
            # shell/Ruby Podfile configuration and error propagation still run.
            for name, content in {
                "git": "#!/bin/sh\nexit 0\n",
                "rsync": "#!/bin/sh\ncat >/dev/null\n",
                "flutter": f"#!{sys.executable}\n" + r'''
import os
from pathlib import Path
import sys

args = sys.argv[1:]
if args[0] == 'create':
    app = Path(args[-1])
    (app / 'ios').mkdir(parents=True)
    (app / 'pubspec.yaml').write_text('dependencies:\n  cupertino_icons: ^1.0.8\n')
elif args[:2] == ['pub', 'get']:
    # Model Flutter creating the Podfile here, not at flutter create time.
    if os.environ['OMIT_PODFILE'] != '1':
        Path('ios/Podfile').write_text("platform :ios, '13.0'\ntarget 'Runner' do\n  use_frameworks!\nend\n")
elif args[:2] == ['build', 'ios']:
    content = Path('ios/Podfile').read_text()
    assert "source 'https://download.agora.io/cocoapods/'" in content, 'missing Agora source'
    assert "source 'https://cdn.cocoapods.org/'" in content, 'missing public source'
    assert "platform :ios, '13.0'" in content and 'use_frameworks!' in content
    assert args == ['build', 'ios', '--simulator', '--no-codesign']
    Path(os.environ['BUILD_MARKER']).touch()
    sys.exit(int(os.environ['BUILD_EXIT']))
else:
    raise AssertionError(args)
''',
            }.items():
                executable = root / "bin" / name
                executable.write_text(content)
                executable.chmod(0o755)
            marker = root / "build-reached"
            environment = dict(os.environ, PATH=f"{root / 'bin'}:{os.environ['PATH']}",
                               OMIT_PODFILE=str(int(omit_podfile)),
                               BUILD_EXIT=str(build_exit), BUILD_MARKER=str(marker))
            result = subprocess.run(["bash", str(script)], cwd=root, env=environment,
                                    text=True, capture_output=True)
            return result, marker.exists()

    def test_generated_consumer_gets_both_sources_before_build(self):
        result, built = self.run_smoke()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(built)

    def test_missing_generated_podfile_stops_before_build(self):
        result, built = self.run_smoke(omit_podfile=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(built)

    def test_build_failure_is_not_hidden(self):
        result, built = self.run_smoke(build_exit=42)
        self.assertTrue(built, result.stderr)
        self.assertEqual(result.returncode, 42)


if __name__ == "__main__":
    unittest.main()
