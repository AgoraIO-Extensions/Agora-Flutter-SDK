#!/usr/bin/env node
// Fetches the Iris OHOS package and installs AgoraRtcSdk.har / AgoraRtcWrapper.har into ./har.
//
// Runs as the ohpm `preInstall` hook. Written in Node (ohpm already needs it) so it works the
// same on macOS, Linux and Windows without bash, curl or unzip.
//
// If ./har already holds the HARs from this exact archive (see .iris-sha256), nothing is
// downloaded, so repeated `ohpm install` runs and offline builds keep working.
'use strict';

const crypto = require('crypto');
const fs = require('fs');
const http = require('http');
const https = require('https');
const path = require('path');
const zlib = require('zlib');

const IRIS_SDK_URL =
  'https://download.agora.io/sdk/release/iris_4.6.70.3-nms32133.1_DCG_OHOS_Video_20261229_0622_82.zip';
const IRIS_SDK_SHA256 = 'f1e0297dc86967f7116df2572ad286fb846c216a6158bea8e8f6f0740a3ac821';

const HAR_DIR = path.join(__dirname, 'har');
const RTC_HAR = path.join(HAR_DIR, 'AgoraRtcSdk.har');
const WRAPPER_HAR = path.join(HAR_DIR, 'AgoraRtcWrapper.har');
const STAMP = path.join(HAR_DIR, '.iris-sha256');
const LOCK_DIR = path.join(HAR_DIR, '.preinstall.lock');

function sha256(buf) {
  return crypto.createHash('sha256').update(buf).digest('hex');
}

function isNonEmptyFile(p) {
  try {
    return fs.statSync(p).size > 0;
  } catch (_) {
    return false;
  }
}

function alreadyInstalled() {
  try {
    return (
      fs.readFileSync(STAMP, 'utf8').trim() === IRIS_SDK_SHA256 &&
      isNonEmptyFile(RTC_HAR) &&
      isNonEmptyFile(WRAPPER_HAR)
    );
  } catch (_) {
    return false;
  }
}

function download(url, redirects = 5) {
  return new Promise((resolve, reject) => {
    const client = url.startsWith('https:') ? https : http;
    const req = client.get(url, (res) => {
      if ([301, 302, 303, 307, 308].includes(res.statusCode) && res.headers.location) {
        res.resume();
        if (redirects <= 0) {
          reject(new Error(`Too many redirects for ${url}`));
          return;
        }
        resolve(download(new URL(res.headers.location, url).toString(), redirects - 1));
        return;
      }
      if (res.statusCode !== 200) {
        res.resume();
        reject(new Error(`HTTP ${res.statusCode} for ${url}`));
        return;
      }
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => resolve(Buffer.concat(chunks)));
      res.on('error', reject);
    });
    req.setTimeout(300000, () => req.destroy(new Error(`Timeout downloading ${url}`)));
    req.on('error', reject);
  });
}

async function downloadWithRetry(url, attempts = 3) {
  let lastErr;
  for (let i = 1; i <= attempts; i++) {
    try {
      return await download(url);
    } catch (e) {
      lastErr = e;
      console.error(`Download attempt ${i}/${attempts} failed: ${e.message}`);
    }
  }
  throw lastErr;
}

// Minimal ZIP reader: lists entries from the central directory and inflates the ones we need.
function readZipEntries(zip) {
  const EOCD_SIG = 0x06054b50;
  let eocd = -1;
  for (let i = zip.length - 22; i >= Math.max(0, zip.length - 22 - 0xffff); i--) {
    if (zip.readUInt32LE(i) === EOCD_SIG) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw new Error('Not a ZIP archive (end of central directory not found)');
  const count = zip.readUInt16LE(eocd + 10);
  let p = zip.readUInt32LE(eocd + 16);
  const entries = [];
  for (let n = 0; n < count; n++) {
    if (zip.readUInt32LE(p) !== 0x02014b50) throw new Error('Corrupt ZIP central directory');
    const method = zip.readUInt16LE(p + 10);
    const compressedSize = zip.readUInt32LE(p + 20);
    const nameLen = zip.readUInt16LE(p + 28);
    const extraLen = zip.readUInt16LE(p + 30);
    const commentLen = zip.readUInt16LE(p + 32);
    const localOffset = zip.readUInt32LE(p + 42);
    const name = zip.toString('utf8', p + 46, p + 46 + nameLen);
    entries.push({ name, method, compressedSize, localOffset });
    p += 46 + nameLen + extraLen + commentLen;
  }
  return entries;
}

function extractEntry(zip, e) {
  const lp = e.localOffset;
  if (zip.readUInt32LE(lp) !== 0x04034b50) throw new Error(`Corrupt ZIP entry ${e.name}`);
  const start = lp + 30 + zip.readUInt16LE(lp + 26) + zip.readUInt16LE(lp + 28);
  const data = zip.subarray(start, start + e.compressedSize);
  if (e.method === 0) return Buffer.from(data);
  if (e.method === 8) return zlib.inflateRawSync(data);
  throw new Error(`Unsupported ZIP compression method ${e.method} for ${e.name}`);
}

function pickOne(entries, test, label) {
  const found = entries.filter((e) => !e.name.endsWith('/') && test(path.posix.basename(e.name)));
  if (found.length !== 1) {
    throw new Error(`The Iris OHOS archive must contain exactly one ${label} (found ${found.length})`);
  }
  return found[0];
}

function writeAtomically(target, data) {
  const tmp = `${target}.tmp-${process.pid}`;
  fs.writeFileSync(tmp, data);
  fs.renameSync(tmp, target);
}

async function main() {
  fs.mkdirSync(HAR_DIR, { recursive: true });
  if (alreadyInstalled()) {
    console.log(`OHOS HAR dependencies already installed in ${HAR_DIR}`);
    return;
  }

  try {
    fs.mkdirSync(LOCK_DIR);
  } catch (_) {
    throw new Error(`Another OHOS HAR installation is already running (remove ${LOCK_DIR} if not)`);
  }

  try {
    const zip = await downloadWithRetry(IRIS_SDK_URL);
    if (sha256(zip) !== IRIS_SDK_SHA256) throw new Error('Iris OHOS archive SHA256 mismatch');

    const entries = readZipEntries(zip);
    const wrapper = extractEntry(zip, pickOne(entries, (n) => n === 'AgoraRtcWrapper.har', 'wrapper HAR'));
    const rtc = extractEntry(zip, pickOne(entries, (n) => /^AgoraRtcSdk.*\.har$/.test(n), 'RTC HAR'));
    if (wrapper.length === 0 || rtc.length === 0) {
      throw new Error('The Iris OHOS archive contains an empty HAR file');
    }

    // Remove the stamp first so an interrupted write never looks like a complete install.
    fs.rmSync(STAMP, { force: true });
    writeAtomically(WRAPPER_HAR, wrapper);
    writeAtomically(RTC_HAR, rtc);
    fs.writeFileSync(STAMP, `${IRIS_SDK_SHA256}\n`);
    console.log(`Installed OHOS HAR dependencies into ${HAR_DIR}`);
  } finally {
    fs.rmSync(LOCK_DIR, { recursive: true, force: true });
  }
}

main().catch((e) => {
  console.error(e.message || e);
  process.exit(1);
});
