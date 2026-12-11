#!/usr/bin/env node

import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { commitUpdates, computeArtifactChecksum } from './update_spm_deps.mjs';

const platformFiles = {
  iOS: 'ios/agora_rtc_engine.podspec',
  macOS: 'macos/agora_rtc_engine.podspec',
  Android: 'android/build.gradle',
  Windows: 'windows/cmake/DownloadSDK.cmake',
};

function values(item, key) {
  const result = item[key] ?? [];
  if (!Array.isArray(result) || result.some((value) => typeof value !== 'string')) {
    throw new Error(`${item.platform}.${key} must be an array of strings`);
  }
  return result;
}

function replaceOne(source, pattern, replacement, description) {
  if ([...source.matchAll(pattern)].length !== 1) {
    throw new Error(`Expected exactly one ${description}; dependency update aborted`);
  }
  return source.replace(pattern, replacement);
}

function replaceBlock(source, kind, prefix, lines) {
  for (const boundary of ['start', 'end']) {
    if (source.split(`${prefix} ${kind} dependencies ${boundary}`).length !== 2) {
      throw new Error(`Missing or duplicate ${kind} dependencies ${boundary} marker`);
    }
  }
  const pattern = new RegExp(
    `^([ \\t]*)${prefix} ${kind} dependencies start[ \\t]*\\r?\\n[\\s\\S]*?^[ \\t]*${prefix} ${kind} dependencies end[ \\t]*\\r?$`,
    'gm',
  );
  return replaceOne(source, pattern, (_match, indent) => [
    `${indent}${prefix} ${kind} dependencies start`,
    ...lines.map((line) => `${indent}${line}`),
    `${indent}${prefix} ${kind} dependencies end`,
  ].join('\n'), `${kind} dependency block`);
}

function parsePod(line) {
  const match = line.match(/^pod\s+(['"])([A-Za-z0-9_+./-]+)\1\s*,\s*(['"])([A-Za-z0-9_.+-]+)\3\s*$/);
  if (!match) throw new Error(`Unsupported CocoaPods dependency: ${line}`);
  return { name: match[2], version: match[4] };
}

function urls(entries) {
  // The shared parser can concatenate adjacent URLs in compact build results.
  return entries.flatMap((entry) => entry.match(/https?:\/\/\S+?(?=\s|https?:\/\/|$)/g) ?? []);
}

function singleUrl(entries, predicate, description) {
  const candidates = [...new Set(urls(entries).filter(predicate))];
  if (candidates.length !== 1) {
    throw new Error(`Expected one ${description} URL, found ${candidates.length}`);
  }
  const url = new URL(candidates[0]);
  if (!['http:', 'https:'].includes(url.protocol) || /['"\\\s$]/.test(candidates[0])) {
    throw new Error(`Invalid ${description} URL`);
  }
  return candidates[0];
}

async function updateCdnPodspec(source, item, checksum) {
  replaceBlock(source, 'cdn', '#', []);
  const prefix = `agora_${item.platform.toLowerCase()}`;
  let updated = source;
  const resolutions = [];
  for (const kind of ['native', 'iris']) {
    const pods = values(item, kind === 'native' ? 'cocoapods' : 'iris_cocoapods');
    const archives = values(item, kind === 'native' ? 'cdn' : 'iris_cdn');
    if (pods.length === 0 && archives.length === 0) continue;
    if (pods.length > 1) throw new Error(`CDN integration requires one ${kind} CocoaPods dependency`);
    const pod = pods.length ? parsePod(pods[0]) : null;
    const podPattern = new RegExp(kind === 'iris'
      ? `^AgoraIrisRTC_${item.platform}[A-Za-z0-9_]*$`
      : `^Agora(?:RtcEngine|Audio)[A-Za-z0-9_]*_${item.platform}(?:_[A-Za-z0-9_]+)?$`);
    if (pod && !podPattern.test(pod.name)) {
      throw new Error(`Unsupported ${item.platform} ${kind} CDN pod: ${pod.name}`);
    }
    // CocoaPods ZIPs have the flat xcframework layout required by prepare_command.
    // Raw build archives may contain extra directories; use them only without pod metadata.
    const url = pod
      ? `https://download.agora.io/sdk/release/${pod.name}-${pod.version}.zip`
      : singleUrl(archives, (value) => (item.platform === 'iOS'
        ? /(?:iOS|Objective|_OC_SDK)/i.test(value)
        : /(?:macOS|_Mac|Mac_|_OC_SDK)/i.test(value)), `${item.platform} ${kind}`);
    const filename = path.basename(new URL(url).pathname);
    const version = pod?.version
      ?? filename.match(/^Agora(?:IrisRTC|RtcEngine|Audio)[A-Za-z0-9_]*-(.+)\.zip$/)?.[1]
      ?? filename.match(/^iris_(.+)_DCG_/i)?.[1]
      ?? (kind === 'native' ? item.version : undefined);
    if (typeof version !== 'string' || !/^[A-Za-z0-9_.+-]+$/.test(version)) {
      throw new Error(`Cannot determine ${item.platform} ${kind} version; provide CocoaPods metadata`);
    }
    const field = `${prefix}_${kind === 'native' ? 'sdk' : 'iris'}`;
    for (const suffix of ['version', 'url', 'sha256']) {
      replaceOne(updated, new RegExp(`^${field}_${suffix} = ['"][^'"\\r\\n]*['"][ \\t]*$`, 'gm'), '', `${field}_${suffix} assignment`);
    }
    resolutions.push({ kind, field, url, version });
  }
  if (resolutions.length === 0) throw new Error(`No usable ${item.platform} CDN dependencies supplied`);
  for (const { kind, field, url, version } of resolutions) {
    const digest = await checksum(url, kind === 'native' ? 'AgoraRtcKit.xcframework' : 'AgoraRtcWrapper.xcframework', `${item.platform} ${kind} CDN`);
    if (!/^[a-f0-9]{64}$/.test(digest)) throw new Error(`Invalid ${kind} CDN SHA256`);
    for (const [suffix, value] of Object.entries({ version, url, sha256: digest })) {
      updated = replaceOne(updated, new RegExp(`^${field}_${suffix} = ['"][^'"\\r\\n]*['"][ \\t]*$`, 'gm'), () => `${field}_${suffix} = '${value}'`, `${field}_${suffix} assignment`);
    }
  }
  return updated;
}

async function resolveUpdate(source, item, checksum) {
  if ((item.platform === 'iOS' || item.platform === 'macOS') && source.includes('# cdn dependencies start')) {
    return updateCdnPodspec(source, item, checksum);
  }
  let updated = source;
  let requested = false;
  for (const kind of ['iris', 'native']) {
    let lines;
    let prefix;
    if (item.platform === 'iOS' || item.platform === 'macOS') {
      prefix = '#';
      lines = values(item, kind === 'iris' ? 'iris_cocoapods' : 'cocoapods').map((line) => {
        const pod = parsePod(line);
        return `s.dependency '${pod.name}', '${pod.version}'`;
      });
      if (lines.length === 0 && values(item, kind === 'iris' ? 'iris_cdn' : 'cdn').length > 0) {
        throw new Error(`${item.platform} podspec uses CocoaPods; provide ${kind} CocoaPods metadata`);
      }
    } else if (item.platform === 'Android') {
      prefix = '//';
      lines = values(item, kind === 'iris' ? 'iris_maven' : 'maven').map((line) => {
        const match = line.match(/^(?:implementation|api)\s+(['"])([A-Za-z0-9_.+:/@-]+)\1\s*$/);
        if (!match) throw new Error(`Unsupported Maven dependency: ${line}`);
        return `api '${match[2]}'`;
      });
    } else {
      prefix = '#';
      const archives = values(item, kind === 'iris' ? 'iris_cdn' : 'cdn');
      lines = archives.length ? [
        `set(${kind === 'iris' ? 'IRIS' : 'NATIVE'}_SDK_DOWNLOAD_URL "${singleUrl(
          archives,
          (url) => kind === 'iris' ? /Standalone/i.test(url) && !/(?:iOS|Mac|Android)/i.test(url) : /Windows/i.test(url),
          `Windows ${kind}`,
        )}")`,
      ] : [];
    }
    if (lines.length) {
      requested = true;
      updated = replaceBlock(updated, kind, prefix, lines);
    }
  }
  if (!requested) throw new Error(`No usable ${item.platform} dependencies supplied`);
  return updated;
}

async function updateDependencies(items, root = process.cwd(), checksum = computeArtifactChecksum) {
  if (!Array.isArray(items)) {
    throw new Error('Dependencies must be a JSON array');
  }
  const updates = [];
  const seen = new Set();
  for (const item of items) {
    if (!item || (!Object.hasOwn(platformFiles, item.platform) && !['Linux', 'Web'].includes(item.platform))) {
      throw new Error(`Unsupported dependency platform: ${item?.platform}`);
    }
    if (seen.has(item.platform)) throw new Error(`Duplicate dependency platform: ${item.platform}`);
    seen.add(item.platform);
    const fields = ['cdn', 'cocoapods', 'maven', 'iris_cocoapods', 'iris_maven', 'iris_cdn'];
    const hasDependencies = fields.map((key) => values(item, key)).some((entries) => entries.length > 0);
    // The shared parser always emits six records, including empty platforms.
    if (!Object.hasOwn(platformFiles, item.platform)) {
      if (hasDependencies) console.log(`${item.platform}: not consumed by the Flutter native updater`);
      continue;
    }
    if (!hasDependencies) continue;
    const filePath = path.join(root, platformFiles[item.platform]);
    const source = await readFile(filePath, 'utf8');
    const content = await resolveUpdate(source, item, checksum);
    updates.push({ filePath, content, changed: content !== source, platform: item.platform });
  }
  if (updates.length === 0) console.log('No Maven/CocoaPods/CDN updates requested for supported Flutter platforms');
  await commitUpdates(updates.filter((update) => update.changed));
  for (const update of updates) {
    console.log(`${update.platform}: ${update.changed ? 'updated' : 'already matches requested dependencies'} (${path.relative(root, update.filePath)})`);
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    let items = JSON.parse(process.argv[2] ?? '');
    if (typeof items === 'string') items = JSON.parse(items);
    await updateDependencies(items);
  } catch (error) {
    console.error(`Dependency update failed: ${error.message}`);
    process.exitCode = 1;
  }
}

export { updateDependencies };
