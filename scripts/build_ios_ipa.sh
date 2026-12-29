#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
  echo 'Building the iOS IPA requires macOS with Xcode.' >&2
  exit 1
fi

cd "$(dirname "${BASH_SOURCE[0]}")/.."

# Verification mode: "full" runs flutter test, the simulator smoke test and
# XCTest before building the IPA; "fast" skips them and only builds the
# release IPA (with artifact validation below). Release packaging defaults
# to fast so it is not gated on simulator verification; the standalone
# "Build DTV iOS IPA" workflow defaults to full. Override with
# DTV_IOS_VERIFY=fast|full.
verify="${DTV_IOS_VERIFY:-}"
if [[ -z "$verify" ]]; then
  if [[ "${GITHUB_WORKFLOW:-}" == 'Build DTV iOS IPA' ]]; then
    verify=full
  else
    verify=fast
  fi
fi
if [[ "$verify" != fast && "$verify" != full ]]; then
  echo "DTV_IOS_VERIFY must be fast or full, got: $verify" >&2
  exit 1
fi
echo "iOS build verification mode: $verify"

xcodebuild -version
flutter --version
flutter pub get --enforce-lockfile

# media_kit_video / media_kit_libs_ios_video podspecs download the mpv
# headers and xcframeworks from GitHub via system("make") during
# `pod install`, and ignore make's exit status: a failed download (build
# #111) silently continues and Swift then fails with a cascade of
# "Cannot find 'mpv_node' ... in scope". Pre-fetch both here with retries
# and verify the artifacts exist, so pod install's make is a no-op and a
# download failure stops the build early with a readable message.
python3 - <<'PY'
import json
import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import unquote, urljoin, urlsplit

config = Path('.dart_tool/package_config.json').resolve()
packages = {p['name']: p for p in json.loads(config.read_text())['packages']}

def root_of(name):
    uri = urljoin(config.as_uri(), packages[name]['rootUri'])
    return Path(unquote(urlsplit(uri).path))

def run_make(cwd, args, label):
    for attempt in range(1, 4):
        result = subprocess.run(['make', *args], cwd=cwd)
        if result.returncode == 0:
            return
        print(f'{label}: make failed (attempt {attempt}/3)', file=sys.stderr)
        if attempt < 3:
            time.sleep(10 * attempt)
    sys.exit(f'error: {label}: mpv download failed after 3 attempts; '
             'check network access to github.com')

libs_ios = root_of('media_kit_libs_ios_video') / 'ios'
run_make(libs_ios, [], 'media_kit_libs_ios_video')
mpv_framework = libs_ios / 'Frameworks' / 'Mpv.xcframework'
if not mpv_framework.is_dir():
    sys.exit(f'error: {mpv_framework} missing after make')

video = root_of('media_kit_video')
headers = video / 'ios' / 'Headers'
run_make(video / 'common' / 'darwin',
         [f'HEADERS_DESTDIR={headers}'], 'media_kit_video headers')
for header in ('client.h', 'render.h', 'render_gl.h'):
    if not (headers / 'mpv' / header).is_file():
        sys.exit(f'error: mpv header {header} missing after make')
print('media_kit mpv headers and frameworks ready')
PY

python3 scripts/prepare_catpaw.py --ios
if [[ "$verify" == full ]]; then
  DTV_CATPAW_TEST_RUNTIME="$PWD/ios/RunnerTests/CatPawRuntime" \
    node --jitless --no-node-snapshot --no-experimental-fetch --test test/catpaw_runtime_test.cjs
  flutter test --no-pub
fi

# Keep the staging paths available to CocoaPods and to both Xcode builds.
export SERIOUS_PYTHON_VERSION=3.13
export SERIOUS_PYTHON_APP="$PWD/build/tvbox/app"
export SERIOUS_PYTHON_SITE_PACKAGES="$PWD/build/tvbox/site-packages"
export SERIOUS_PYTHON_BUNDLE_ID=com.hoowhoami.echotv
export SERIOUS_PYTHON_DARWIN_SPM=false
dart run serious_python:main package python/tvbox --platform iOS -r -r -r python/tvbox/requirements.txt
python3 scripts/prepare_ios_python.py

# Some wheels provide only a single simulator architecture. Select an existing
# slice for this host before CocoaPods copies the frameworks into the app.
python3 - <<'PY'
import json
from pathlib import Path
from urllib.parse import unquote, urljoin, urlsplit

config = Path('.dart_tool/package_config.json').resolve()
packages = json.loads(config.read_text())['packages']
plugin = next(package for package in packages if package['name'] == 'serious_python_darwin')
root = Path(unquote(urlsplit(urljoin(config.as_uri(), plugin['rootUri'])).path))
addon = root / 'darwin/pods-runner-frameworks-addon.sh'
script = addon.read_text()
original = '        slice="ios-arm64_x86_64-simulator"'
replacement = '''        slice="ios-arm64_x86_64-simulator"
        if [[ ! -d "$full_framework_path/$slice/$framework_name.framework" ]]; then
            slice="ios-$(uname -m)-simulator"
        fi
        if [[ ! -d "$full_framework_path/$slice/$framework_name.framework" ]]; then
            echo "error: No simulator framework for $(uname -m): $full_framework_path" >&2
            exit 1
        fi'''
if replacement not in script:
    if script.count(original) != 1:
        raise SystemExit('Unexpected serious_python CocoaPods framework script')
    addon.write_text(script.replace(original, replacement))
PY

bundle_id=com.hoowhoami.echotv
if [[ "$verify" == full ]]; then
simulator_config=$(xcrun simctl list devices available -j | python3 -c '
import json
import sys

groups = json.load(sys.stdin)["devices"]
ios_runtimes = [key for key in groups if key.startswith("com.apple.CoreSimulator.SimRuntime.iOS-")]
ios_runtimes.sort(key=lambda key: tuple(map(int, key.split("-")[1:])), reverse=True)
for runtime in ios_runtimes:
    for device in groups[runtime]:
        if device["deviceTypeIdentifier"].startswith("com.apple.CoreSimulator.SimDeviceType.iPhone-"):
            print(device["deviceTypeIdentifier"], runtime)
            sys.exit(0)
sys.exit("No iPhone simulator is available. Install an iOS runtime in Xcode.")
')
read -r device_type runtime <<< "$simulator_config"

flutter build ios --simulator --debug --no-pub
simulator_id=$(xcrun simctl create 'DTV smoke test' "$device_type" "$runtime")
trap 'xcrun simctl shutdown "$simulator_id" || true; xcrun simctl delete "$simulator_id" || true' EXIT
xcrun simctl boot "$simulator_id"
xcrun simctl bootstatus "$simulator_id" -b
xcrun simctl install "$simulator_id" build/ios/iphonesimulator/Runner.app
xcrun simctl launch "$simulator_id" "$bundle_id"
test_result_dir=$(mktemp -d "$PWD/build/ios/test-results.XXXXXX")
xcrun simctl terminate "$simulator_id" "$bundle_id"
xctest_options=(
  -workspace ios/Runner.xcworkspace -scheme Runner -configuration Debug
  -destination "platform=iOS Simulator,id=$simulator_id"
)
xcodebuild "${xctest_options[@]}" build-for-testing 2>&1 | tee "$test_result_dir/build-for-testing.log"

run_ios_tests() {
  local group="$1"
  shift

  # XCTest launches a new host for each group. NodeMobile stays running for the
  # lifetime of the host that executes the CatPaw test.
  xcrun simctl terminate "$simulator_id" "$bundle_id" >/dev/null 2>&1 || true
  printf '\nRunning iOS XCTest group %s\n' "$group"
  xcodebuild "${xctest_options[@]}" -parallel-testing-enabled NO \
    -resultBundlePath "$test_result_dir/$group.xcresult" "$@" test-without-building \
    2>&1 | tee "$test_result_dir/$group.log"
}

report_ios_test_failure() {
  local group="$1"
  local status="$2"
  local test_result="$test_result_dir/$group.xcresult"
  local test_log="$test_result_dir/$group.log"

  printf '\n::error title=iOS XCTest %s::xcodebuild exited with status %s\n' "$group" "$status"
  if [[ -d "$test_result" ]]; then
    xcrun xcresulttool get test-results summary --path "$test_result" || true
  fi
  grep -n -A 4 -E 'Test Case .* failed|^Failing tests:|^Testing failed:|^xcodebuild: error:|Restarting after unexpected exit|XCTAssert' \
    "$test_log" | tail -n 100 || true
}

catpaw_test=RunnerTests/RunnerTests/testCatPawImportsAndSearchesWithEmbeddedJitlessNode
runner_status=0
catpaw_status=0
run_ios_tests runner "-skip-testing:$catpaw_test" || runner_status=$?
run_ios_tests catpaw "-only-testing:$catpaw_test" || catpaw_status=$?
if (( runner_status != 0 )); then
  report_ios_test_failure runner "$runner_status"
fi
if (( catpaw_status != 0 )); then
  report_ios_test_failure catpaw "$catpaw_status"
fi
if (( runner_status != 0 )); then
  exit "$runner_status"
fi
if (( catpaw_status != 0 )); then
  exit "$catpaw_status"
fi
xcrun simctl shutdown "$simulator_id"
xcrun simctl delete "$simulator_id"
trap - EXIT
fi

flutter build ios --release --no-codesign --no-pub

app=build/ios/iphoneos/Runner.app
info="$app/Info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$info")" = "$bundle_id"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$info")" = DTV
test "$(/usr/libexec/PlistBuddy -c 'Print :DTPlatformName' "$info")" = iphoneos
test ! -e "$app/embedded.mobileprovision"
test ! -e "$app/_CodeSignature/CodeResources"
executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$info")
xcrun lipo "$app/$executable" -verify_arch arm64
test -f "$app/Frameworks/NodeMobile.framework/NodeMobile"
xcrun lipo "$app/Frameworks/NodeMobile.framework/NodeMobile" -verify_arch arm64
test -f "$app/Frameworks/App.framework/flutter_assets/assets/catpaw/runtime.zip"
python_entry=$(find "$app" -path '*/python.bundle/app/main.py' -print -quit)
test -n "$python_entry"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$info")
build_number=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$info")

output_dir=build/ios/artifacts
mkdir -p "$output_dir"
staging_dir=$(mktemp -d "$output_dir/.package.XXXXXX")
trap 'rm -r -- "$staging_dir"' EXIT

ipa="DTV-${version}+${build_number}-iOS-unsigned.ipa"
mkdir "$staging_dir/Payload"
ditto "$app" "$staging_dir/Payload/Runner.app"
ditto -c -k --keepParent "$staging_dir/Payload" "$staging_dir/$ipa"
unzip -tq "$staging_dir/$ipa"
unzip -p "$staging_dir/$ipa" 'Payload/Runner.app/Info.plist' | cmp - "$info"
mv -f "$staging_dir/$ipa" "$output_dir/$ipa"
shasum -a 256 "$output_dir/$ipa"
