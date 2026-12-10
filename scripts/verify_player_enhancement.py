"""Check the shipped libmpv against existing local UHD fixtures, without a window.

This checks option support, media metadata and software decode progression.
It cannot establish GPU presentation smoothness or HDR display quality.
"""
import argparse
import ctypes as ct
import json
from pathlib import Path
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--fixtures', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    mpv = ct.CDLL(str((args.fixtures / 'libmpv-2.dll').resolve()))
    mpv.mpv_create.restype = ct.c_void_p
    for name in ['mpv_initialize', 'mpv_terminate_destroy']:
        getattr(mpv, name).argtypes = [ct.c_void_p]
    for name in ['mpv_set_option_string', 'mpv_set_property_string']:
        getattr(mpv, name).argtypes = [ct.c_void_p, ct.c_char_p, ct.c_char_p]
    mpv.mpv_get_property_string.argtypes = [ct.c_void_p, ct.c_char_p]
    mpv.mpv_get_property_string.restype = ct.c_void_p
    mpv.mpv_free.argtypes = [ct.c_void_p]
    mpv.mpv_command.argtypes = [ct.c_void_p, ct.POINTER(ct.c_char_p)]

    def get(handle, name):
        ptr = mpv.mpv_get_property_string(handle, name.encode())
        if not ptr:
            return None
        try:
            return ct.string_at(ptr).decode()
        finally:
            mpv.mpv_free(ptr)

    report = {'limitations': 'Headless software decoding; no GPU, hardware decode, HDR or 4K60 frame-presentation validation.',
              'samples': []}
    for name in ['4k-h264.mp4', '4k-hevc10.mkv']:
        handle = mpv.mpv_create()
        try:
            for key, value in {'vo': 'null', 'ao': 'null', 'hwdec': 'no',
                               'terminal': 'no', 'idle': 'yes', 'pause': 'yes'}.items():
                assert mpv.mpv_set_option_string(handle, key.encode(), value.encode()) >= 0, key
            assert mpv.mpv_initialize(handle) >= 0
            options = {
                'video-sync': 'audio', 'framedrop': 'vo', 'hr-seek-framedrop': 'yes',
                'demuxer-max-bytes': str(256 * 1024 * 1024),
                'demuxer-max-back-bytes': str(64 * 1024 * 1024),
                'cache': 'yes', 'cache-secs': '30', 'demuxer-readahead-secs': '30',
                'scale': 'bilinear', 'dscale': 'bilinear', 'cscale': 'bilinear',
                'deband': 'no', 'interpolation': 'no',
            }
            accepted = {}
            for key, value in options.items():
                assert mpv.mpv_set_property_string(handle, key.encode(), value.encode()) >= 0, key
                accepted[key] = get(handle, key)
            cmd = (ct.c_char_p * 4)(b'loadfile', str((args.fixtures / name).resolve()).encode(), b'replace', None)
            assert mpv.mpv_command(handle, cmd) >= 0
            deadline = time.monotonic() + 15
            while get(handle, 'width') is None and time.monotonic() < deadline:
                time.sleep(.05)
            assert get(handle, 'width') == '3840'
            assert get(handle, 'height') == '2160'
            assert get(handle, 'hwdec-current') == 'no'
            assert float(get(handle, 'container-fps') or 0) > 0
            assert mpv.mpv_set_property_string(handle, b'pause', b'no') >= 0
            deadline = time.monotonic() + 8
            position = 0
            while position < 3 and time.monotonic() < deadline:
                time.sleep(.1)
                position = float(get(handle, 'time-pos') or 0)
            assert position >= 3, (name, position)
            metadata = {key: get(handle, key) for key in [
                'hwdec-current', 'video-format', 'video-codec', 'width', 'height',
                'container-fps', 'estimated-vf-fps', 'packet-video-bitrate', 'video-bitrate',
                'decoder-frame-drop-count', 'frame-drop-count',
                'video-params/primaries', 'video-params/gamma', 'track-list/0/demux-bitrate']}
            report['mpv_version'] = get(handle, 'mpv-version')
            report['samples'].append({'name': name, 'options': accepted, 'metadata': metadata,
                                      'position': position, 'passed': True})
        finally:
            mpv.mpv_terminate_destroy(handle)
    args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding='utf-8')
    print('Passed: 2 UHD codecs, 13 accepted playback options, actual decoder and metadata queries.')


if __name__ == '__main__':
    main()
