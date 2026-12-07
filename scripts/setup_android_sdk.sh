#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

: "${FLUTTER_ROOT:?Set up Flutter before installing Android build tools.}"
sdk_root="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [[ -z "$sdk_root" ]]; then
  echo 'ANDROID_HOME or ANDROID_SDK_ROOT must point to the Android SDK.' >&2
  exit 1
fi
command -v sdkmanager >/dev/null

# Read the same defaults used by android/app/build.gradle.kts. A Flutter upgrade
# must not silently leave CI installing the previous Flutter version's NDK.
extension="$FLUTTER_ROOT/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt"
ndk_version=$(sed -nE 's/^[[:space:]]*val ndkVersion: String = "([0-9.]+)".*/\1/p' "$extension")
compile_sdk=$(sed -nE 's/^[[:space:]]*val compileSdkVersion: Int = ([0-9]+).*/\1/p' "$extension")
cmake_version=$(sed -nE 's/^[[:space:]]*version = "([0-9.]+)".*/\1/p' android/app/build.gradle.kts)
# Default Build Tools revision for the Android Gradle plugin in settings.gradle.kts.
build_tools_version=34.0.0
if [[ ! "$ndk_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ||
      ! "$compile_sdk" =~ ^[0-9]+$ ||
      ! "$cmake_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo 'Could not resolve Flutter NDK/SDK or project CMake version.' >&2
  exit 1
fi

verify_tools() {
  local ndk="$sdk_root/ndk/$ndk_version"
  local build_tools="$sdk_root/build-tools/$build_tools_version"
  local revision compiler cmake
  [[ -f "$ndk/source.properties" ]] || return 1
  revision=$(sed -nE 's/^Pkg.Revision[[:space:]]*=[[:space:]]*([^[:space:]]+)[[:space:]]*$/\1/p' "$ndk/source.properties")
  [[ "$revision" == "$ndk_version" ]] || return 1
  compiler=$(find -L "$ndk/toolchains/llvm/prebuilt" -maxdepth 3 -type f -path '*/bin/clang' -print -quit 2>/dev/null) || return 1
  [[ -n "$compiler" && -x "$compiler" ]] || return 1
  cmake="$sdk_root/cmake/$cmake_version/bin/cmake"
  [[ -x "$cmake" && -f "$sdk_root/platforms/android-$compile_sdk/android.jar" &&
     -x "$build_tools/aapt" && -x "$build_tools/apksigner" ]] || return 1
}

echo "Installing Android SDK $compile_sdk, Build Tools $build_tools_version, NDK $ndk_version and CMake $cmake_version."
df -h "$sdk_root"
for delay in 15 30 0; do
  if sdkmanager --sdk_root="$sdk_root" --install \
      'platform-tools' "platforms;android-$compile_sdk" \
      "build-tools;$build_tools_version" \
      "ndk;$ndk_version" "cmake;$cmake_version" && verify_tools; then
    echo "Verified Android SDK $compile_sdk, Build Tools $build_tools_version, NDK $ndk_version and CMake $cmake_version."
    exit 0
  fi
  if (( delay == 0 )); then
    echo "::error::Android SDK installation is incomplete; SDK $compile_sdk, Build Tools $build_tools_version, NDK $ndk_version and CMake $cmake_version are required."
    df -h "$sdk_root"
    exit 1
  fi
  echo "::warning::Android SDK download or verification failed; retrying in ${delay}s."
  sleep "$delay"
done
