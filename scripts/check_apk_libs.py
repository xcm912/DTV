#!/usr/bin/env python3
"""Fail packaging if any ABI in the APK is missing a native runtime lib.

CatPaw shipped without libc++_shared.so (libnode.so links it) and only
failed on Jason's TV with a dlopen error. This check runs in CI against
the built APK so a missing library breaks the build, not the TV.
"""
import sys
import zipfile

ABIS = ("armeabi-v7a", "arm64-v8a", "x86_64")
REQUIRED = (
    "libapp.so",
    "libflutter.so",
    "libc++_shared.so",  # STL: libnode.so + dtv_catpaw_node depend on it
    "libnode.so",  # CatPaw JS runtime
    "libdtv_catpaw_node.so",
    "libdtv_hiker_js.so",  # Haikuo QuickJS runtime
    "libpython3.13.so",  # TVBox py runtime
)


def missing_libs(names):
    present = set(names)
    return [
        f"lib/{abi}/{lib}"
        for abi in ABIS
        for lib in REQUIRED
        if f"lib/{abi}/{lib}" not in present
    ]


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: check_apk_libs.py <apk>")
    with zipfile.ZipFile(sys.argv[1]) as apk:
        missing = missing_libs(apk.namelist())
    if missing:
        raise SystemExit("APK missing native libraries:\n" + "\n".join(missing))
    print(f"APK native libraries OK ({len(ABIS)} ABIs x {len(REQUIRED)} libs)")


if __name__ == "__main__":
    main()
