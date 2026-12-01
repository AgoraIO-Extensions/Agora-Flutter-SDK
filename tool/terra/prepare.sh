#!/usr/bin/env bash
set -e
set -x

MY_PATH=$(realpath $(dirname "$0"))

pushd ${MY_PATH}

rm -rf .yarnrc.yml
rm -rf yarn.lock

echo "nodeLinker: node-modules" >> .yarnrc.yml
echo "enableImmutableInstalls: false" >> .yarnrc.yml
YARN_VERSION=$(node -p "require('./package.json').packageManager.replace(/^yarn@/, '')")
yarn set version "$YARN_VERSION"
# Yarn 4+ blocks git dependencies unless explicitly allowed (YN0080).
# Select the configured Yarn version before using this key.
cat >> .yarnrc.yml <<'EOF'
approvedGitRepositories:
  - "ssh://git@github.com/AgoraIO-Extensions/terra.git"
  - "ssh://git@github.com/AgoraIO-Extensions/terra_shared_configs.git"
EOF
yarn

popd