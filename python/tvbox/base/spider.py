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
