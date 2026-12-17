import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtemp, mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);
const ciDirectory = path.dirname(fileURLToPath(import.meta.url));
const generatedPodfile = [
  'source "https://cdn.cocoapods.org/"',
  "source 'https://example.invalid/private/'",
  '# preserve consumer settings',
  '',
].join('\n');
const flutterStub = `#!${process.execPath}
const fs = require('node:fs');
const path = require('node:path');
const args = process.argv.slice(2);
const platform = process.env.SMOKE_TEST_PLATFORM;
if (args[0] === 'create') {
  const app = args.at(-1);
  fs.mkdirSync(path.join(app, platform), { recursive: true });
  fs.writeFileSync(path.join(app, 'pubspec.yaml'), 'dependencies:\\n  cupertino_icons: ^1.0.8\\n');
} else if (args[0] === 'pub' && args[1] === 'get') {
  if (!fs.readFileSync('pubspec.yaml', 'utf8').includes('agora_rtc_engine:')) process.exit(2);
  // Match Flutter's timing: no Podfile until the plugin has been added.
  if (process.env.SMOKE_TEST_USE_PODS === 'true') {
    fs.writeFileSync(path.join(platform, 'Podfile'), ${JSON.stringify(generatedPodfile)});
  }
  fs.writeFileSync('.pub-get-finished', 'ok');
} else if (args[0] === 'build') {
  if (!fs.existsSync('.pub-get-finished')) process.exit(3);
  const podfile = path.join(platform, 'Podfile');
  fs.writeFileSync(process.env.SMOKE_TEST_OBSERVATION, JSON.stringify({
    platform: args[1],
    podfile: fs.existsSync(podfile) ? fs.readFileSync(podfile, 'utf8') : null,
    args,
  }));
} else { process.exit(4); }
`;

for (const platform of ['ios', 'macos']) {
  for (const usePods of [true, false]) {
    test(`${platform} smoke configures generated CocoaPods consumers (pods=${usePods})`, async (t) => {
      const root = await mkdtemp(path.join(os.tmpdir(), 'agora-smoke-config-'));
      t.after(() => rm(root, { recursive: true, force: true }));
      const bin = path.join(root, 'bin');
      await mkdir(bin);
      const observation = path.join(root, 'observation.json');
      for (const [name, source] of [
        ['flutter', flutterStub],
        // Packaging is outside this test's scope; exercise the real smoke
        // script and Ruby configurator without copying or building the SDK.
        ['git', '#!/bin/sh\nexit 0\n'],
        ['rsync', '#!/bin/sh\ncat > /dev/null\n'],
      ]) {
        await writeFile(path.join(bin, name), source, { mode: 0o755 });
      }
      await execFileAsync('bash', [path.join(ciDirectory, `run_flutter_${platform}_published_package_smoke_test.sh`)], {
        env: {
          ...process.env,
          PATH: `${bin}${path.delimiter}${process.env.PATH}`,
          SMOKE_TEST_PLATFORM: platform,
          SMOKE_TEST_USE_PODS: String(usePods),
          SMOKE_TEST_OBSERVATION: observation,
        },
      });
      const result = JSON.parse(await readFile(observation, 'utf8'));
      assert.equal(result.platform, platform);
      if (platform === 'ios') {
        assert.ok(result.args.includes('--simulator'));
        assert.ok(result.args.includes('--no-codesign'));
      }
      if (usePods) {
        for (const url of [
          'https://download.agora.io/cocoapods/',
          'https://download.shengwang.cn/cocoapods/',
          'https://cdn.cocoapods.org/',
        ]) {
          assert.equal(result.podfile.split(url).length - 1, 1, url);
        }
        assert.match(result.podfile, /https:\/\/example\.invalid\/private\//);
        assert.match(result.podfile, /# preserve consumer settings/);
      } else {
        assert.equal(result.podfile, null);
      }
    });
  }
}
