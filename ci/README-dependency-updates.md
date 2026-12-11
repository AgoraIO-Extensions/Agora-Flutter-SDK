# Updating SDK dependencies

`bash ci/run_update_deps.sh '<parsed dependencies JSON>'` remains the entry point.
It requires Node 22+ (already configured by `run_update_deps.yml`).
The input is the existing shared dependency parser's array of platform records;
stringified JSON is also accepted. SwiftPM updates continue through
`update_spm_deps.mjs` with the original build-result text.

- iOS/macOS CocoaPods, Android Gradle and Windows CMake use their existing
  `iris dependencies` / `native dependencies` marker blocks.
- Apple CDN podspecs use the existing `cdn dependencies` block and
  `agora_ios_sdk_*` / `agora_ios_iris_*` assignments (or `agora_macos_*`).
  CocoaPods metadata selects the corresponding flat ZIP on `download.agora.io`;
  raw build archives are not substituted when pod metadata is present.
  Without pod metadata, `cdn` / `iris_cdn` can supply one explicit platform URL.
  The version comes from the ZIP name, or the parser's `version` for Native.
  The updater downloads the archive, verifies the root xcframework and computes
  its SHA256 before changing the version, URL and checksum together.
- Only supplied Native/Iris dependencies are changed. Repeating the same input
  succeeds with an explicit `already matches` result.
- Missing/duplicate markers, invalid records, ambiguous URLs and download/layout
  failures abort the update. All requested platforms are resolved before any
  files are written. Empty platform records are skipped because the shared
  parser always emits six platforms. Linux/Web records are explicitly reported
  as not consumed, preserving the existing Flutter platform scope.

Run the regression checks with:

```sh
node --test ci/update_native_deps.test.mjs ci/update_spm_deps.test.mjs
```
