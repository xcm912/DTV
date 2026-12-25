"""Common helpers for TVBox Python sources."""

import base64
import re


class Spider:
    def init(self, extend=''):
        pass

    def fetch(self, url, params=None, headers=None, cookies=None, timeout=20, **options):
        import requests
        return requests.get(url, params=params, headers=headers, cookies=cookies,
                            timeout=timeout, **options)

    def post(self, url, data=None, headers=None, cookies=None, timeout=20, **options):
        import requests
        return requests.post(url, data=data, headers=headers, cookies=cookies,
                             timeout=timeout, **options)

    def html(self, content):
        from lxml import etree
        return etree.HTML(content)

    def regStr(self, content, expression, group=1):
        match = re.search(expression, content, re.S)
        return match.group(group) if match else ''

    def removeHtmlTags(self, content):
        return re.sub(r'<[^>]+>', '', content)

    def getCache(self, key):
        return getattr(self, '_cache', {}).get(key)

    def setCache(self, key, value):
        if not hasattr(self, '_cache'):
            self._cache = {}
        self._cache[key] = value

    def delCache(self, key):
        getattr(self, '_cache', {}).pop(key, None)

    def base64Encode(self, content):
        data = content.encode() if isinstance(content, str) else content
        return base64.b64encode(data).decode()

    def base64Decode(self, content):
        return base64.b64decode(content).decode()

    def getProxyUrl(self, *args, **options):
        raise NotImplementedError('此站源需要 TVBox 本地代理接口')


class NetCompat:
    """self.net for TVBox py sources, stdlib-only.

    Many sources (e.g. 南瓜影视) call self.net.req(...) and only fall back
    to `requests` when the host provides no net. On Android TV the bundled
    requests stack can fail to import (native charset_normalizer), which
    silently turned every request into an empty list ("TV 没数据") while
    the same source worked on Windows. urllib is always available.
    """

    def __init__(self):
        import http.cookiejar
        import ssl
        import urllib.request

        self._ssl = ssl._create_unverified_context()
        self._opener = urllib.request.build_opener(
            urllib.request.HTTPSHandler(context=self._ssl),
            urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()),
        )
        self._cache = {}

    def req(self, url, options=None):
        import gzip
        import json as _json
        import urllib.error
        import urllib.parse
        import urllib.request
        import zlib

        opts = options or {}
        headers = {str(k): str(v) for k, v in (opts.get('headers') or {}).items()}
        if opts.get('cookie'):
            headers['Cookie'] = str(opts['cookie'])
        headers.setdefault('Accept-Encoding', 'gzip, deflate')
        method = str(opts.get('method') or 'GET').upper()
        data = None
        if method == 'POST':
            post_type = str(opts.get('postType') or '').lower()
            body = opts.get('body')
            payload = opts.get('data')
            if body is not None:
                data = body if isinstance(body, bytes) else str(body).encode()
            elif post_type == 'json' or isinstance(payload, (dict, list)):
                data = _json.dumps(payload).encode()
                headers.setdefault('Content-Type', 'application/json')
            elif isinstance(payload, dict):
                data = urllib.parse.urlencode(payload).encode()
                headers.setdefault(
                    'Content-Type', 'application/x-www-form-urlencoded')
            elif payload is not None:
                data = str(payload).encode()
        request = urllib.request.Request(
            str(url), data=data, headers=headers, method=method)
        timeout = max(1.0, float(opts.get('timeout') or 8000) / 1000.0)
        try:
            with self._opener.open(request, timeout=timeout) as resp:
                content = resp.read()
                resp_headers = dict(resp.headers.items())
                code = resp.status
        except urllib.error.HTTPError as error:
            content = error.read() if error.fp else b''
            resp_headers = dict(error.headers.items()) if error.headers else {}
            code = error.code
        except Exception as error:
            return {'code': 0, 'content': b'', 'headers': {},
                    'error': str(error)}
        encoding = (resp_headers.get('Content-Encoding') or '').lower()
        try:
            if content[:2] == b'\x1f\x8b' or encoding == 'gzip':
                content = gzip.decompress(content)
            elif encoding == 'deflate':
                content = zlib.decompress(content)
        except Exception:
            pass
        return {'code': code, 'content': content,
                'headers': resp_headers, 'error': ''}

    def sleep(self, ms):
        import time
        time.sleep(max(0.0, float(ms or 0) / 1000.0))

    def json(self, url, options=None):
        import json as _json
        resp = self.req(url, options)
        if int(resp.get('code') or 0) != 200:
            return {}
        try:
            return _json.loads(resp['content'].decode('utf-8', 'ignore'))
        except Exception:
            return {}

    def map(self, items, func, workers=4):
        from concurrent.futures import ThreadPoolExecutor
        items = list(items or [])
        if not items or not callable(func):
            return []
        with ThreadPoolExecutor(
                max_workers=max(1, min(int(workers or 4), len(items)))) as pool:
            return list(pool.map(lambda pair: func(pair[1], pair[0]),
                                 list(enumerate(items))))

    def batch(self, items, workers=4):
        return self.map(items, lambda item, _i: self.req(
            item.get('url') or '' if isinstance(item, dict) else str(item),
            item if isinstance(item, dict) else None), workers)

    def cached(self, key, options=None, loader=None):
        import time
        ttl = float((options or {}).get('ttl') or 0) / 1000.0
        now = time.time()
        hit = self._cache.get(key)
        if hit and now - hit[0] < ttl:
            return hit[1]
        value = loader() if callable(loader) else None
        self._cache[key] = (now, value)
        return value
