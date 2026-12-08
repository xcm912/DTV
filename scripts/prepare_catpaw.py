#!/usr/bin/env python3
"""Prepare pinned Node runtimes for DTV builds; run before flutter build."""
import argparse
import hashlib
import json
import shutil
import subprocess
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MOBILE_VERSION = '18.20.4'
WINDOWS_VERSION = '22.21.1'
MOBILE_SHA256 = {
    'android': 'bd7321eaa1a7602fbe0bb87302df2d79d87835cf4363fbdd17c350dbb485c2af',
    'ios': '8c5ca3a0d1e38de7f182a5642593e82593b820efd375a14b3ecafc4bcfee620e',
}

def download(url, destination):
    if destination.exists():
        return
    destination.parent.mkdir(parents=True, exist_ok=True)
    print('Downloading', url, flush=True)
    request = urllib.request.Request(url, headers={'User-Agent': 'DTV-CatPaw'})
    with urllib.request.urlopen(request, timeout=90) as response, destination.with_suffix('.part').open('wb') as output:
        shutil.copyfileobj(response, output)
    destination.with_suffix('.part').replace(destination)

def extract(filename, destination):
    destination.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(filename) as archive:
        for name in archive.namelist():
            target = (destination / name).resolve()
            if not target.is_relative_to(destination.resolve()):
                raise ValueError('Unsafe archive path: ' + name)
        archive.extractall(destination)

def pack():
    runtime = ROOT / 'nodejs/catpaw'
    if not (runtime / 'node_modules/fastify/package.json').exists():
        raise SystemExit('Run npm ci --ignore-scripts in nodejs/catpaw first.')
    destination = ROOT / 'assets/catpaw/runtime.zip'
    destination.parent.mkdir(parents=True, exist_ok=True)
    temporary = destination.with_suffix('.zip.tmp')
    with zipfile.ZipFile(temporary, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for filename in sorted(runtime.rglob('*')):
            if filename.is_file() and not {'.bin', '.catpaw-imports'}.intersection(filename.parts):
                relative = filename.relative_to(runtime)
                content = filename.read_bytes()
                if relative.parts[-3:] == ('node_modules', 'fast-uri', 'index.js'):
                    # NodeMobile builds without ICU. Check the same ASCII range
                    # in every installed copy, including AJV's nested dependency.
                    content = content.replace(rb'/\P{ASCII}/u', rb'/[^\x00-\x7F]/u')
                info = zipfile.ZipInfo(relative.as_posix(), date_time=(2026, 1, 1, 0, 0, 0))
                info.compress_type = zipfile.ZIP_DEFLATED
                info.external_attr = 0o644 << 16
                archive.writestr(info, content)
    temporary.replace(destination)
    print('Packed runtime:', destination.stat().st_size, 'bytes', flush=True)

def prepare_ios_test_runtime():
    # Only the XCTest bundle includes these files. Production uses runtime.zip.
    destination = ROOT / 'ios/RunnerTests/CatPawRuntime'
    extract(ROOT / 'assets/catpaw/runtime.zip', destination)

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--android', action='store_true')
    parser.add_argument('--ios', action='store_true')
    parser.add_argument('--windows', action='store_true')
    parser.add_argument('--pack', action='store_true')
    args = parser.parse_args()
    platforms = args.android or args.ios or args.windows
    if platforms:
        npm = shutil.which('npm')
        if not npm:
            raise SystemExit('Install Node.js with npm before preparing the CatPaw runtime.')
        subprocess.run([npm, 'ci', '--ignore-scripts', '--no-audit', '--no-fund'],
                       cwd=ROOT / 'nodejs/catpaw', check=True)
    hashes = {}
    for platform in ('android', 'ios'):
        if getattr(args, platform):
            name = f'nodejs-mobile-v{MOBILE_VERSION}-{platform}.zip'
            filename = ROOT / 'build/catpaw-downloads' / name
            download(f'https://github.com/nodejs-mobile/nodejs-mobile/releases/download/v{MOBILE_VERSION}/{name}', filename)
            digest = hashlib.sha256(filename.read_bytes()).hexdigest()
            if digest != MOBILE_SHA256[platform]:
                raise SystemExit('NodeMobile SHA256 mismatch: ' + platform)
            hashes[name] = digest
            extract(filename, ROOT / 'native/catpaw' / (platform + '-sdk'))
    if args.windows:
        name = f'node-v{WINDOWS_VERSION}-win-x64.zip'
        filename = ROOT / 'build/catpaw-downloads' / name
        sums = filename.parent / f'node-v{WINDOWS_VERSION}-SHASUMS256.txt'
        download(f'https://nodejs.org/dist/v{WINDOWS_VERSION}/{name}', filename)
        download(f'https://nodejs.org/dist/v{WINDOWS_VERSION}/SHASUMS256.txt', sums)
        digest = hashlib.sha256(filename.read_bytes()).hexdigest()
        expected = next(line.split()[0] for line in sums.read_text().splitlines() if line.split()[-1] == name)
        if digest != expected:
            raise SystemExit('Node Windows SHA256 mismatch')
        hashes[name] = digest
        extract(filename, ROOT / 'build/catpaw-node')
    if args.pack or platforms:
        pack()
    if args.ios:
        prepare_ios_test_runtime()
    if hashes:
        (ROOT / 'build/catpaw-downloads/verified-hashes.json').write_text(json.dumps(hashes, indent=2))
        print(json.dumps(hashes, indent=2), flush=True)

if __name__ == '__main__':
    main()
