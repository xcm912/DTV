#!/usr/bin/env python3
"""Use charset-normalizer's Python implementation on every iOS architecture."""
import argparse
import subprocess
import sys
from pathlib import Path

ARCHITECTURES = ('iphoneos.arm64', 'iphonesimulator.arm64', 'iphonesimulator.x86_64')


def prepare(site_packages):
    # Some iOS wheels ship the optional mypyc accelerator only for arm64.
    # CocoaPods would convert it into an xcframework with no Intel simulator
    # slice. The wheel also ships md.py, which implements the same detector.
    packages = [site_packages / arch / 'charset_normalizer' for arch in ARCHITECTURES]
    for package in packages:
        if not (package / 'md.py').is_file():
            raise RuntimeError(f'charset-normalizer Python implementation missing: {package}')
        if any(package.glob('cd.*.so')) and not (package / 'cd.py').is_file():
            raise RuntimeError(f'charset-normalizer Python coherence detector missing: {package}')
    removed = []
    for package in packages:
        for filename in package.rglob('*'):
            if filename.is_file() and filename.suffix in {'.so', '.dylib', '.pyd', '.fwork'}:
                filename.unlink()
                removed.append(filename)
    print(f'iOS charset-normalizer: Python implementation on all 3 architectures; removed {len(removed)} optional binaries')
    return removed


def verify(site_packages):
    # This detector uses only Python's standard library. Validate each staged
    # architecture with the host interpreter before CocoaPods creates frameworks.
    code = '''
import sys
sys.path.insert(0, sys.argv[1])
from pathlib import Path
from charset_normalizer import from_bytes
from charset_normalizer import md
assert Path(md.__file__).resolve().is_relative_to(Path(sys.argv[1]).resolve()), md.__file__
assert md.__file__.endswith('.py'), md.__file__
text = "\\u4e2d\\u6587\\u6d4b\\u8bd5"
assert str(from_bytes(text.encode('utf-8')).best()) == text
print('charset-normalizer Python import and UTF-8 detection passed:', sys.argv[1])
'''
    for arch in ARCHITECTURES:
        subprocess.run([sys.executable, '-I', '-B', '-c', code, str((site_packages / arch).resolve())], check=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--site-packages', type=Path, default=Path('build/tvbox/site-packages'))
    site_packages = parser.parse_args().site_packages
    prepare(site_packages)
    verify(site_packages)
