"""Generate synthetic SD/HD/UHD clips and probe the shipped Windows libmpv.

This headless decode check does not validate GPU rendering, HDR output, or
iPhone/Android hardware decoding. No binaries from the reference IPA are copied.
"""
import argparse
import ctypes as ct
import hashlib
import json
from pathlib import Path
import plistlib
import struct
import subprocess
import time
import zipfile


def inspect_ipa(path):
    with zipfile.ZipFile(path) as archive:
        info_path = next(n for n in archive.namelist()
                         if n.startswith('Payload/') and n.count('/') == 2
                         and n.endswith('/Info.plist'))
        info = plistlib.loads(archive.read(info_path))
        binary = archive.read(info_path[:-10] + info['CFBundleExecutable'])
        frameworks = [n.split('/')[-2] for n in archive.namelist()
                      if '/Frameworks/' in n and n.endswith('/Info.plist')]
        return {
            'file': path.name,
            'sha256': hashlib.sha256(path.read_bytes()).hexdigest(),
            'application': info['CFBundleName'],
            'minimum_ios': info.get('MinimumOSVersion'),
            'macho_cpu_type': struct.unpack_from('<I', binary, 4)[0],
            'KSPlayer_symbols': b'$s8KSPlayer' in binary,
            'KSPlayer_resource_bundle': any('KSPlayer_KSPlayer.bundle' in n for n in archive.namelist()),
            'player_frameworks': [n for n in frameworks if n in {
                'libmpv.framework', 'FFmpeg.framework', 'Libavcodec.framework',
                'Libavformat.framework', 'mdk.framework'}],
            'direct_binary_transplant': False,
        }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--ffmpeg', type=Path, required=True)
    parser.add_argument('--windows-package', type=Path, required=True)
    parser.add_argument('--reference-ipa', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    dll_path = args.output / 'libmpv-2.dll'
    with zipfile.ZipFile(args.windows_package) as archive:
        entry = next(n for n in archive.namelist() if n.endswith('libmpv-2.dll'))
        dll_path.write_bytes(archive.read(entry))
    mpv = ct.CDLL(str(dll_path.resolve()))
    mpv.mpv_create.restype = ct.c_void_p
    mpv.mpv_initialize.argtypes = [ct.c_void_p]
    mpv.mpv_set_option_string.argtypes = [ct.c_void_p, ct.c_char_p, ct.c_char_p]
    mpv.mpv_set_property_string.argtypes = [ct.c_void_p, ct.c_char_p, ct.c_char_p]
    mpv.mpv_get_property_string.argtypes = [ct.c_void_p, ct.c_char_p]
    mpv.mpv_get_property_string.restype = ct.c_void_p
    mpv.mpv_free.argtypes = [ct.c_void_p]
    mpv.mpv_command.argtypes = [ct.c_void_p, ct.POINTER(ct.c_char_p)]
    mpv.mpv_terminate_destroy.argtypes = [ct.c_void_p]

    def get(handle, name):
        ptr = mpv.mpv_get_property_string(handle, name.encode())
        if not ptr:
            return None
        try:
            return ct.string_at(ptr).decode()
        finally:
            mpv.mpv_free(ptr)

    properties = {
        'video-sync': 'audio', 'framedrop': 'decoder+vo', 'hr-seek-framedrop': 'yes',
        'demuxer-max-bytes': str(128 * 1024 * 1024),
        'demuxer-max-back-bytes': str(32 * 1024 * 1024),
        'cache': 'yes', 'cache-secs': '30', 'demuxer-readahead-secs': '30',
    }
    cases = [
        ('4k-h264', 3840, 2160, 'libx264', 'yuv420p', ['-preset', 'ultrafast', '-b:v', '16M'], 'mp4'),
        ('4k-hevc10', 3840, 2160, 'libx265', 'yuv420p10le',
         ['-preset', 'ultrafast', '-crf', '26', '-x265-params', 'pools=4:frame-threads=2:log-level=error'], 'mkv'),
        ('1080p-h264', 1920, 1080, 'libx264', 'yuv420p', ['-preset', 'ultrafast'], 'mp4'),
        ('480p-h264', 854, 480, 'libx264', 'yuv420p', ['-preset', 'ultrafast'], 'mp4'),
    ]
    report = {
        'reference': inspect_ipa(args.reference_ipa),
        'runtime': {'package': args.windows_package.name,
                    'libmpv_sha256': hashlib.sha256(dll_path.read_bytes()).hexdigest()},
        'limitations': ['headless Windows software decoding only',
                       'no iOS/Android hardware, GPU presentation or HDR validation',
                       'synthetic samples do not cover all source servers or codecs'],
        'samples': [],
    }
    for name, width, height, codec, pixel, extra, extension in cases:
        clip = args.output / f'{name}.{extension}'
        print('Encoding/probing ' + name, flush=True)
        if not clip.exists():
            command = [str(args.ffmpeg), '-hide_banner', '-loglevel', 'error', '-y',
                       '-f', 'lavfi', '-i', f'testsrc2=size={width}x{height}:rate=24',
                       '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000',
                       '-t', '6', '-c:v', codec, '-pix_fmt', pixel, *extra,
                       '-c:a', 'aac', '-b:a', '128k', str(clip)]
            subprocess.run(command, check=True, timeout=240, capture_output=True)
        handle = mpv.mpv_create()
        try:
            for key, value in {'vo': 'null', 'ao': 'null', 'hwdec': 'no',
                               'terminal': 'no', 'idle': 'yes', 'keep-open': 'yes',
                               'pause': 'yes'}.items():
                assert mpv.mpv_set_option_string(handle, key.encode(), value.encode()) >= 0, key
            assert mpv.mpv_initialize(handle) >= 0
            accepted = {}
            for key, value in properties.items():
                code = mpv.mpv_set_property_string(handle, key.encode(), value.encode())
                assert code >= 0, (key, code)
                accepted[key] = get(handle, key)
            report['runtime']['mpv_version'] = get(handle, 'mpv-version')
            command = (ct.c_char_p * 4)(b'loadfile', str(clip.resolve()).encode(), b'replace', None)
            assert mpv.mpv_command(handle, command) >= 0
            deadline = time.monotonic() + 15
            while get(handle, 'video-params/w') is None and time.monotonic() < deadline:
                time.sleep(.05)
            assert int(get(handle, 'video-params/w') or 0) == width, name
            assert int(get(handle, 'video-params/h') or 0) == height, name
            assert mpv.mpv_set_property_string(handle, b'pause', b'no') >= 0
            deadline = time.monotonic() + 8
            samples = []
            while time.monotonic() < deadline:
                pos = float(get(handle, 'time-pos') or 0)
                if pos > 0:
                    samples.append({'time': pos, 'avsync': get(handle, 'avsync')})
                if pos >= 3:
                    break
                time.sleep(.1)
            assert samples and samples[-1]['time'] >= 3, (name, samples[-3:])
            avsync = [abs(float(sample['avsync'])) for sample in samples
                      if sample['avsync'] is not None]
            assert avsync and max(avsync) <= 0.1, (name, avsync)
            entry = {
                'name': name, 'bytes': clip.stat().st_size,
                'sha256': hashlib.sha256(clip.read_bytes()).hexdigest(),
                'width': width, 'height': height, 'video_codec': get(handle, 'video-codec'),
                'audio_codec': get(handle, 'audio-codec-name'),
                'pixel_format': get(handle, 'video-params/pixelformat'),
                'hwdec': get(handle, 'hwdec-current'),
                'progress_seconds': samples[-1]['time'],
                'max_abs_avsync_seconds': max(avsync),
                'applied_properties': accepted,
                'passed': True,
            }
            assert entry['audio_codec'], entry
            report['samples'].append(entry)
            print(json.dumps(entry), flush=True)
        finally:
            mpv.mpv_terminate_destroy(handle)
    destination = args.output / 'uhd-player-report.json'
    destination.write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding='utf-8')
    print('Saved ' + str(destination), flush=True)


if __name__ == '__main__':
    main()
