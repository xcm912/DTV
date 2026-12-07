#!/usr/bin/env python3
"""Headless libmpv decoder smoke test; streams media without writing a copy."""
import ctypes
import json
import sys
import time
from pathlib import Path

library, address, raw_headers = sys.argv[1:4]
mpv = ctypes.CDLL(str(Path(library).resolve()))
mpv.mpv_create.restype = ctypes.c_void_p
mpv.mpv_initialize.argtypes = [ctypes.c_void_p]
mpv.mpv_set_option_string.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p]
mpv.mpv_get_property.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int, ctypes.c_void_p]
mpv.mpv_command.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_char_p)]
mpv.mpv_terminate_destroy.argtypes = [ctypes.c_void_p]
handle = mpv.mpv_create()
def option(key, value):
    if mpv.mpv_set_option_string(handle, key.encode(), value.encode()) < 0:
        raise RuntimeError('libmpv option failed: ' + key)
def prop(key, format_id, value):
    return mpv.mpv_get_property(handle, key.encode(), format_id, ctypes.byref(value)) >= 0
try:
    for key, value in {'vo':'null','ao':'null','terminal':'no','config':'no','load-scripts':'no','cache':'yes'}.items():
        option(key, value)
    headers = json.loads(raw_headers)
    for key, value in headers.items():
        if key.lower() == 'user-agent': option('user-agent', str(value))
        elif key.lower() == 'referer': option('referrer', str(value))
    other = [f'{key}: {value}' for key, value in headers.items() if key.lower() not in ('user-agent','referer')]
    if other: option('http-header-fields', ','.join(other))
    if mpv.mpv_initialize(handle) < 0: raise RuntimeError('libmpv initialization failed')
    command = (ctypes.c_char_p * 3)(b'loadfile', address.encode(), None)
    if mpv.mpv_command(handle, command) < 0: raise RuntimeError('Media load failed')
    end = time.monotonic() + 40
    result = {'decoded':False}
    while time.monotonic() < end:
        position, width, height = ctypes.c_double(), ctypes.c_int64(), ctypes.c_int64()
        if prop('time-pos', 5, position) and prop('width', 4, width) and prop('height', 4, height):
            if position.value >= 1 and width.value > 0 and height.value > 0:
                result = {'decoded':True,'seconds':round(position.value,2),'width':width.value,'height':height.value}
                break
        time.sleep(.1)
    print(json.dumps(result))
finally:
    mpv.mpv_terminate_destroy(handle)
