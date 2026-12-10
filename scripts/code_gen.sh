#!/usr/bin/env bash
set -e
set -x

RTC_VERSION=$1
MY_PATH=$(realpath $(dirname "$0"))
PROJECT_ROOT=$(realpath ${MY_PATH}/..)

pushd ${PROJECT_ROOT}

flutter --version

flutter packages get

bash ${PROJECT_ROOT}/tool/terra/build.sh ${RTC_VERSION}

bash ${MY_PATH}/flutter-build-runner.sh

bash ${PROJECT_ROOT}/tool/testcase_gen/build.sh

dart format .

# Compile an independent old consumer after regeneration, before publishing a PR.
flutter test test/codegen_legacy_media_engine_test.dart

popd
