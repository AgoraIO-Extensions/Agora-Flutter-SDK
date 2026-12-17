import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { updateDependencies } from './update_native_deps.mjs';

const exec = promisify(execFile);
const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const files = ['ios/agora_rtc_engine.podspec', 'macos/agora_rtc_engine.podspec', 'android/build.gradle', 'windows/cmake/DownloadSDK.cmake'];
const digest = 'a'.repeat(64);
// CDN configuration from release/6.6 (PR #2719), including interpolated URLs.
const cdnPodspec = `agora_ios_sdk_version = '4.6.4.2'
agora_ios_sdk_url = "https://download.agora.io/sdk/release/AgoraRtcEngine_Special_iOS-#{agora_ios_sdk_version}.zip"
agora_ios_sdk_sha256 = '37bc083fa98d928ed80b395c6e1e3fd8a26f780ddbb451d495a1bc6b728c3b57'
agora_ios_iris_version = '4.6.4.2-build.1'
agora_ios_iris_url = "https://download.agora.io/sdk/release/AgoraIrisRTC_iOS-#{agora_ios_iris_version}.zip"
agora_ios_iris_sha256 = 'a2acafd2b1a0a6038b42e6e8e4d1e719ceeb3367deab5fb3bca57d1ceaf58b9c'
Pod::Spec.new do |s|
  # cdn dependencies start
  s.prepare_command = <<-CMD
    bash ./scripts/download_ios_sdk.sh --native-url "#{agora_ios_sdk_url}" --native-sha256 "#{agora_ios_sdk_sha256}" --iris-url "#{agora_ios_iris_url}" --iris-sha256 "#{agora_ios_iris_sha256}" --dest ./libs
  CMD
  s.vendored_frameworks = 'libs/*.xcframework'
  # cdn dependencies end
end
`;
const dependencies = [
  { platform: 'iOS', cocoapods: ["pod 'AgoraRtcEngine_Special_iOS', '4.9.1.LITE'"], iris_cocoapods: ["pod 'AgoraIrisRTC_iOS', '4.9.1-test.2'"] },
  { platform: 'macOS', cocoapods: ["pod 'AgoraRtcEngine_macOS_Preview', '4.9.1'"], iris_cocoapods: ["pod 'AgoraIrisRTC_macOS', '4.9.1-test.2'"] },
  { platform: 'Android', maven: ["implementation 'io.agora.rtc:agora-special-full:4.9.1.LITE'"], iris_maven: ["api 'io.agora.rtc:iris-rtc:4.9.1-test.2'"] },
  { platform: 'Windows', cdn: ['https://download.agora.io/sdk/Agora_Mac.ziphttps://download.agora.io/sdk/Agora_Windows_4.9.1.zip https://download.agora.io/sdk/Agora_Android.zip'], iris_cdn: ['https://download.agora.io/sdk/iris_4.9.1_Unity.zip', 'https://download.agora.io/sdk/iris_4.9.1_Standalone.zip'] },
];
const parserRecords = (records) => ['iOS', 'macOS', 'Android', 'Windows', 'Linux', 'Web'].map((platform) => ({
  platform, product_type: '', version: '', iris_version: '',
  cdn: [], cocoapods: [], maven: [], iris_cocoapods: [], iris_maven: [], iris_cdn: [],
  ...records.find((record) => record.platform === platform),
}));

async function workspace(t, ios = null) {
  const root = await mkdtemp(path.join(os.tmpdir(), 'agora-native-deps-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  for (const file of files) {
    await mkdir(path.dirname(path.join(root, file)), { recursive: true });
    let content = await readFile(path.join(repo, file), 'utf8');
    // Run the same regression suite on both CocoaPods and CDN release branches.
    if (file === files[0] && ios) content = ios;
    if (file === files[0] && !ios && !content.includes('# iris dependencies start')) {
      content = "Pod::Spec.new do |s|\n  # iris dependencies start\n  s.dependency 'AgoraIrisRTC_iOS', '4.6.4-build.4'\n  # iris dependencies end\n  # native dependencies start\n  s.dependency 'AgoraRtcEngine_iOS', '4.6.4'\n  # native dependencies end\nend\n";
    }
    await writeFile(path.join(root, file), content);
  }
  return root;
}
const snapshot = (root) => Promise.all(files.map((file) => readFile(path.join(root, file), 'utf8')));

test('existing four-platform manifests update, preserve unrelated code, and are idempotent', async (t) => {
  const root = await workspace(t);
  await updateDependencies(parserRecords(dependencies), root);
  const first = await snapshot(root);
  assert.match(first[0], /s.dependency 'AgoraRtcEngine_Special_iOS', '4.9.1.LITE'/);
  assert.match(first[0], /s.dependency 'AgoraIrisRTC_iOS', '4.9.1-test.2'/);
  assert.match(first[1], /s.dependency 'AgoraRtcEngine_macOS_Preview', '4.9.1'/);
  assert.match(first[2], /api 'io.agora.rtc:agora-special-full:4.9.1.LITE'/);
  assert.match(first[3], /NATIVE_SDK_DOWNLOAD_URL "https:\/\/download.agora.io\/sdk\/Agora_Windows_4.9.1.zip"/);
  assert.match(first[3], /IRIS_SDK_DOWNLOAD_URL "https:\/\/download.agora.io\/sdk\/iris_4.9.1_Standalone.zip"/);
  assert.match(first[2], /android \{/);
  await updateDependencies(parserRecords(dependencies), root);
  assert.deepEqual(await snapshot(root), first);
});

test('Iris-only update preserves Native and the other three platforms', async (t) => {
  const root = await workspace(t);
  const before = await snapshot(root);
  await updateDependencies([{ platform: 'iOS', iris_cocoapods: dependencies[0].iris_cocoapods }], root);
  const after = await snapshot(root);
  assert.match(after[0], /'4.9.1-test.2'/);
  const nativeBlock = /# native dependencies start[\s\S]*?# native dependencies end/;
  const nativeBefore = before[0].match(nativeBlock)?.[0];
  assert.ok(nativeBefore, 'Native dependency block must exist before the update');
  assert.equal(after[0].match(nativeBlock)?.[0], nativeBefore);
  assert.deepEqual(after.slice(1), before.slice(1));
});

test('CDN podspec updates URLs, versions and checksums using published pod ZIPs', async (t) => {
  const root = await workspace(t, cdnPodspec);
  const requested = [];
  await updateDependencies([{ ...dependencies[0], iris_cdn: ['https://download.agora.io/sdk/raw_Standalone.zip'] }], root, async (...args) => {
    requested.push(args);
    return digest;
  });
  const [ios] = await snapshot(root);
  assert.deepEqual(requested, [
    ['https://download.agora.io/sdk/release/AgoraRtcEngine_Special_iOS-4.9.1.LITE.zip', 'AgoraRtcKit.xcframework', 'iOS native CDN'],
    ['https://download.agora.io/sdk/release/AgoraIrisRTC_iOS-4.9.1-test.2.zip', 'AgoraRtcWrapper.xcframework', 'iOS iris CDN'],
  ]);
  assert.match(ios, /agora_ios_sdk_version = '4.9.1.LITE'/);
  assert.match(ios, /agora_ios_iris_version = '4.9.1-test.2'/);
  assert.equal(ios.split(digest).length, 3);
  assert.match(ios, /s.prepare_command/);
  assert.doesNotMatch(ios, /s.dependency/);
});

test('workflow passes parser output as quoted data and runs updater regressions', async () => {
  const workflow = await readFile(path.join(repo, '.github/workflows/run_update_deps.yml'), 'utf8');
  const step = workflow.split('- name: Update dependencies with parsed dependencies content')[1].split('- name:')[0];
  assert.match(step, /PARSED_DEPENDENCIES: \$\{\{ steps.parse_dependencies_content.outputs.matches \}\}/);
  assert.match(step, /bash ci\/run_update_deps.sh "\$PARSED_DEPENDENCIES"/);
  assert.doesNotMatch(step, /run_update_deps.sh \$\{\{/);
  assert.match(workflow, /node --test ci\/update_native_deps.test.mjs/);
});

test('missing or duplicate markers, malformed input and late failures preserve every original', async (t) => {
  const cases = [
    { item: dependencies[0], alter: (s) => s.replace('# iris dependencies start', '# removed') },
    { item: dependencies[0], alter: (s) => s + '\n# native dependencies start\n' },
    { item: { platform: 'iOS', iris_cocoapods: ["pod 'bad'; system('echo bad')"] } },
    { item: { platform: 'Android', maven: ['implementation "bad"; println("bad")'] } },
    { item: { platform: 'macOS', cocoapods: 'not an array' } },
    { item: { platform: 'iOS', cocoapods: [''] } },
    { item: { platform: 'iOS', iris_cdn: ['https://download.agora.io/ios.zip'] } },
    { item: { platform: 'Windows', cdn: ['https://example.com/Windows1.zip', 'https://example.com/Windows2.zip'] } },
    { item: { platform: 'Windows', cdn: ['https://example.com/Windows${INJECT}.zip'] } },
    { item: { platform: 'unknown' } },
    { item: null },
  ];
  for (const { item, alter } of cases) {
    const root = await workspace(t);
    if (alter) await writeFile(path.join(root, files[0]), alter((await snapshot(root))[0]));
    const before = await snapshot(root);
    await assert.rejects(updateDependencies([dependencies[1], item], root));
    assert.deepEqual(await snapshot(root), before);
  }
  const root = await workspace(t);
  const before = await snapshot(root);
  await assert.rejects(updateDependencies([dependencies[0], dependencies[0]], root), /Duplicate/);
  await assert.rejects(updateDependencies(null, root), /JSON array/);
  assert.deepEqual(await snapshot(root), before);
});

test('CDN download failure or unsupported assignment leaves all platforms unchanged', async (t) => {
  const root = await workspace(t, cdnPodspec);
  const before = await snapshot(root);
  await assert.rejects(updateDependencies([dependencies[1], dependencies[0]], root, async () => { throw new Error('download failed'); }), /download failed/);
  assert.deepEqual(await snapshot(root), before);
  await writeFile(path.join(root, files[0]), cdnPodspec.replace('agora_ios_sdk_sha256 =', 'obsolete_sha256 ='));
  await assert.rejects(updateDependencies([dependencies[0]], root, async () => { assert.fail('must validate before downloading'); }), /agora_ios_sdk_sha256/);
});

test('shell entry point handles JSON and stringified JSON, and returns failure', async (t) => {
  const root = await workspace(t);
  const entry = path.join(repo, 'ci/run_update_deps.sh');
  const input = JSON.stringify(parserRecords([dependencies[2]]));
  await exec('bash', [entry, input], { cwd: root });
  await exec('bash', [entry, JSON.stringify(input)], { cwd: root });
  await assert.rejects(exec('bash', [entry, '[{"platform":"unknown"}]'], { cwd: root }), /Unsupported dependency platform/);
  await assert.rejects(exec('bash', [entry, '{invalid'], { cwd: root }), /Dependency update failed/);
  await exec('bash', [entry, '[]'], { cwd: root });
  await exec('bash', [entry, JSON.stringify(parserRecords([]))], { cwd: root });
  const unsupported = await exec('bash', [entry, JSON.stringify(parserRecords([{ platform: 'Linux', cdn: ['https://download.agora.io/Linux.zip'] }]))], { cwd: root });
  assert.match(unsupported.stdout, /Linux: not consumed/);
});

test('CDN-only input computes the real archive SHA256 and rejects wrong framework layout', async (t) => {
  const root = await workspace(t, cdnPodspec);
  await mkdir(path.join(root, 'AgoraRtcWrapper.xcframework'));
  await writeFile(path.join(root, 'AgoraRtcWrapper.xcframework/Info.plist'), 'test archive');
  await exec('zip', ['-qr', 'fixture.zip', 'AgoraRtcWrapper.xcframework'], { cwd: root });
  const bytes = await readFile(path.join(root, 'fixture.zip'));
  const server = createServer((_request, response) => { response.writeHead(200); response.end(bytes); });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise((resolve) => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  await updateDependencies([{ platform: 'iOS', iris_cdn: [`${base}/AgoraIrisRTC_iOS-4.9.1-test.2.zip`] }], root);
  const afterIris = await snapshot(root);
  assert.ok(afterIris[0].includes(createHash('sha256').update(bytes).digest('hex')));
  assert.match(afterIris[0], /agora_ios_sdk_version = '4.6.4.2'/);
  await assert.rejects(updateDependencies([{ platform: 'iOS', cdn: [`${base}/AgoraRtcEngine_iOS-4.9.1.zip`] }], root), /AgoraRtcKit.xcframework at archive root/);
  assert.deepEqual(await snapshot(root), afterIris);
});
