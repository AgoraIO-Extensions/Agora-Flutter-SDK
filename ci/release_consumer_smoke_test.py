import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / 'ci/run_flutter_release_consumer_smoke_test.sh'
WORKFLOW = ROOT / '.github/workflows/release_consumer_smoke.yml'

FAKE_FLUTTER = r'''#!/usr/bin/env python3
import os, sys
from pathlib import Path
root = Path(os.environ['CONSUMER_TEST_ROOT'])
args = sys.argv[1:]
platform = os.environ['CONSUMER_PLATFORM']
plugin = os.environ['PACKAGE_NAME']
mode = root / 'mode'
if args[0] == 'config' and 'swift-package-manager' in args[1]:
    mode.write_text('cocoapods' if args[1].startswith('--no-') else 'swiftpm')
elif args[0] == 'create':
    assert mode.exists(), 'Configure the dependency manager before creating the project'
    app = Path(args[-1])
    (app / platform).mkdir(parents=True)
    (app / 'lib').mkdir()
    (app / 'pubspec.yaml').write_text('dependencies:\n  flutter:\n    sdk: flutter\n')
    (app / platform / 'Podfile').write_text('platform :ios, "13.0"\n')
elif args[0] == 'build':
    podfile = Path(platform) / 'Podfile'
    sources = podfile.read_text()
    assert "source 'https://download.agora.io/cocoapods/'" in sources
    assert "source 'https://cdn.cocoapods.org/'" in sources
    assert 'platform :ios, "13.0"' in sources
    assert f'{plugin}:' in Path('pubspec.yaml').read_text()
    if os.environ.get('CONSUMER_TEST_FAILURE'):
        sys.exit(42)
    if mode.read_text() == 'swiftpm':
        manifest = Path(platform) / 'Flutter/ephemeral/Packages/FlutterGeneratedPluginSwiftPackage/Package.swift'
        if os.environ.get('CONSUMER_TEST_MISSING') != 'manifest':
            manifest.parent.mkdir(parents=True, exist_ok=True)
            plugins = [plugin, 'iris_method_channel']
            manifest.write_text(''.join(f'.package(name: "{p}", path: "plugin"),\n'
                                       for p in plugins if p != os.environ.get('CONSUMER_TEST_MISSING')))
        if os.environ.get('CONSUMER_TEST_FALLBACK'):
            (Path(platform) / 'Podfile.lock').write_text('  - ' + os.environ['CONSUMER_TEST_FALLBACK'] + ' (1.0):\n')
    (root / 'built').touch()
'''


class ConsumerSmokeChecks(unittest.TestCase):
    def test_supported_matrix_follows_each_platform_manifest(self):
        workflow = json.loads(subprocess.check_output([
            'ruby', '-ryaml', '-rjson', '-e', 'puts YAML.load_file(ARGV[0]).to_json', str(WORKFLOW),
        ], text=True))
        step = next(step for step in workflow['jobs']['prepare']['steps'] if step.get('id') == 'matrix')
        for plugin, platforms in [('agora_rtc_engine', []), ('agora_rtc_engine', ['ios']),
                                  ('shengwang_rtc_engine', ['ios', 'macos'])]:
            with self.subTest(plugin=plugin, platforms=platforms), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                package = root / 'release-package'
                package.mkdir()
                (package / 'pubspec.yaml').write_text(f'name: {plugin}\n')
                for platform in platforms:
                    manifest = package / platform / plugin / 'Package.swift'
                    manifest.parent.mkdir(parents=True)
                    manifest.touch()
                env = dict(os.environ, GITHUB_OUTPUT=str(root / 'output'), GITHUB_STEP_SUMMARY=str(root / 'summary'))
                subprocess.run(['bash', '-e', '-c', step['run']], cwd=root, env=env, check=True)
                rows = json.loads((root / 'output').read_text().removeprefix('matrix='))['include']
                self.assertEqual({row['platform'] for row in rows if row['dependency_manager'] == 'swiftpm'}, set(platforms))
                self.assertEqual({row['platform'] for row in rows if row['dependency_manager'] != 'swiftpm'},
                                 {'ios', 'macos', 'windows', 'android', 'web'})
                if len(platforms) < 2:
                    self.assertIn('not scheduled', (root / 'summary').read_text())

    def run_consumer(self, platform='ios', manager='swiftpm', source='git', plugin='agora_rtc_engine', **overrides):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            flutter = root / 'flutter'
            flutter.write_text(FAKE_FLUTTER)
            flutter.chmod(0o755)
            env = dict(os.environ, CONSUMER_TEST_ROOT=str(root), FLUTTER_BIN=str(flutter),
                       CONSUMER_PLATFORM=platform, APPLE_DEPENDENCY_MANAGER=manager, PACKAGE_SOURCE=source,
                       PACKAGE_NAME=plugin, RELEASE_VERSION='6.5.5-sp.45310', GIT_URL='https://example.invalid/sdk.git',
                       **overrides)
            result = subprocess.run(['bash', str(SCRIPT)], cwd=root, env=env, capture_output=True, text=True)
            return result, (root / 'built').exists()

    def test_apple_consumers_get_sources_and_keep_requested_manager(self):
        for platform in ['ios', 'macos']:
            for manager in ['cocoapods', 'swiftpm']:
                for source in ['git', 'pub']:
                    with self.subTest(platform=platform, manager=manager, source=source):
                        result, built = self.run_consumer(platform, manager, source, plugin='shengwang_rtc_engine')
                        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                        self.assertTrue(built)

    def test_swiftpm_missing_plugins_and_fallback_are_rejected(self):
        for missing in ['manifest', 'agora_rtc_engine', 'iris_method_channel']:
            with self.subTest(missing=missing):
                result, _ = self.run_consumer(CONSUMER_TEST_MISSING=missing)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('not integrated through SwiftPM', result.stdout)
        for plugin in ['agora_rtc_engine', 'iris_method_channel']:
            with self.subTest(fallback=plugin):
                result, _ = self.run_consumer(CONSUMER_TEST_FALLBACK=plugin)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('unexpectedly fell back to CocoaPods', result.stdout)

    def test_build_failure_is_preserved(self):
        result, built = self.run_consumer(CONSUMER_TEST_FAILURE='1')
        self.assertEqual(result.returncode, 42)
        self.assertFalse(built)

    def test_source_configuration_is_idempotent(self):
        with tempfile.TemporaryDirectory() as directory:
            podfile = Path(directory) / 'Podfile'
            original = 'source "https://cdn.cocoapods.org/"\nplatform :ios, "13.0"\n'
            podfile.write_text(original)
            for _ in range(2):
                subprocess.run(['ruby', str(ROOT / 'ci/configure_cocoapods_sources.rb'), str(podfile)], check=True)
            self.assertEqual(podfile.read_text(), "source 'https://download.agora.io/cocoapods/'\n\n" + original)


if __name__ == '__main__':
    unittest.main()
