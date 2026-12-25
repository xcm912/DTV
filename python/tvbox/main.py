"""JSON requests on DTV's in-process Python bridge."""

import ast
from collections import deque
import importlib.util
import inspect
import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from queue import Full, Queue
import re
import secrets
import sys
import threading
from urllib.parse import parse_qsl, urlencode, urlsplit

from base.spider import NetCompat, Spider


METHODS = {
    'home': 'homeContent', 'recommend': 'homeVideoContent',
    'category': 'categoryContent', 'search': 'searchContent',
    'detail': 'detailContent', 'player': 'playerContent',
}


class SpiderQueue:
    """Run different stations concurrently and keep each station's state ordered."""

    def __init__(self, handle):
        self.handle = handle
        self.ready = Queue()
        self.search_ready = Queue()
        self.search_workers = 0
        self.pending = {}
        self.count = 0
        self.lock = threading.Lock()

    def put(self, request):
        identity = request.get('source')
        if not isinstance(identity, str):
            identity = ''
        with self.lock:
            if self.count >= 128:
                raise Full
            waiting = self.pending.setdefault(identity, deque())
            waiting.append(request)
            self.count += 1
            if len(waiting) == 1:
                self.schedule(identity, request)

    def schedule(self, identity, request):
        queue = self.search_ready if self.search_workers and request.get('operation') == 'search' else self.ready
        queue.put(identity)

    def start_search_workers(self, count=16):
        for _ in range(count):
            try:
                threading.Thread(target=self.run, args=(self.search_ready,), daemon=True).start()
            except RuntimeError:
                break
            self.search_workers += 1

    def start_interactive_workers(self, count=3):
        for _ in range(count):
            try:
                threading.Thread(target=self.run, daemon=True).start()
            except RuntimeError:
                break

    def run(self, ready=None):
        if ready is None:
            ready = self.ready
        while True:
            identity = ready.get()
            with self.lock:
                waiting = self.pending[identity]
                request = waiting[0]
            try:
                self.handle(request)
            finally:
                with self.lock:
                    waiting.popleft()
                    self.count -= 1
                    if waiting:
                        self.schedule(identity, waiting[0])
                    else:
                        del self.pending[identity]


class SpiderHost:
    def __init__(self, root):
        self.root = Path(root)
        self.instances = {}
        self.proxy_server = None
        self.proxy_tokens = {}
        self.proxy_lock = threading.Lock()

    def proxy_url(self, identity, params=None):
        with self.proxy_lock:
            token = self.proxy_tokens.setdefault(identity, secrets.token_urlsafe(24))
            if self.proxy_server is None:
                host = self

                class Handler(BaseHTTPRequestHandler):
                    def log_message(self, *args):
                        pass

                    def do_GET(self):
                        host.serve_proxy(self)

                    def do_HEAD(self):
                        host.serve_proxy(self)

                self.proxy_server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
                threading.Thread(target=self.proxy_server.serve_forever, daemon=True).start()
            address = f'http://127.0.0.1:{self.proxy_server.server_port}/proxy/{token}'
        return address + ('?' + urlencode(params) if params else '')

    def serve_proxy(self, request):
        target = urlsplit(request.path)
        identity = next((key for key, token in self.proxy_tokens.copy().items()
                         if target.path == f'/proxy/{token}'), None)
        spider = self.instances.get(identity)
        if spider is None:
            request.send_error(404)
            return
        try:
            result = spider.localProxy(dict(parse_qsl(target.query, keep_blank_values=True)))
            code, mime, body = result[:3]
            if isinstance(body, str):
                body = body.encode('utf-8')
            if body is None:
                body = b''
            if not isinstance(body, bytes) or not 100 <= int(code) <= 599:
                raise ValueError('Invalid proxy response')
            headers = result[3] if len(result) > 3 and isinstance(result[3], dict) else {}
        except Exception:
            request.send_error(502)
            return
        request.send_response(int(code))
        request.send_header('Content-Type', mime if isinstance(mime, str) and '\n' not in mime and '\r' not in mime else 'application/octet-stream')
        request.send_header('Content-Length', str(len(body)))
        for name, value in headers.items():
            if (isinstance(name, str) and isinstance(value, str) and
                    re.fullmatch(r'[A-Za-z0-9-]+', name) and not re.search(r'[\r\n]', value) and
                    name.lower() not in {'content-type', 'content-length', 'transfer-encoding', 'connection'}):
                request.send_header(name, value)
        request.end_headers()
        if request.command != 'HEAD':
            try:
                request.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass

    def load(self, identity, path):
        if identity in self.instances:
            return self.instances[identity]
        name = 'dtv_spider_' + identity
        spec = importlib.util.spec_from_file_location(name, path)
        module = importlib.util.module_from_spec(spec)
        sys.modules[name] = module
        try:
            spec.loader.exec_module(module)
            spider = module.Spider()
            if getattr(spider, 'net', None) is None:
                spider.net = NetCompat()
            if callable(getattr(spider, 'localProxy', None)):
                if getattr(type(spider), 'getProxyUrl', None) in (None, Spider.getProxyUrl):
                    spider.getProxyUrl = lambda *args, **kwargs: self.proxy_url(identity)
                if not callable(getattr(spider, 'proxyUrl', None)):
                    spider.proxyUrl = lambda params: self.proxy_url(identity, params)
            for action, method in METHODS.items():
                if action != 'recommend' and not callable(getattr(spider, method, None)):
                    raise ValueError(f'Spider 缺少接口：{method}')
            init = getattr(spider, 'init', None)
            if callable(init):
                if inspect.signature(init).parameters:
                    init('')
                else:
                    init()
        except BaseException:
            sys.modules.pop(name, None)
            raise
        self.instances[identity] = spider
        return spider

    def invoke(self, request):
        operation = request['operation']
        identity = request.get('source', '')
        if not re.fullmatch('[a-f0-9]{64}', identity):
            raise ValueError('无效的站源标识')
        path = self.root / (identity + '.py')
        if operation == 'forget':
            spider = self.instances.pop(identity, None)
            sys.modules.pop('dtv_spider_' + identity, None)
            with self.proxy_lock:
                self.proxy_tokens.pop(identity, None)
            destroy = getattr(spider, 'destroy', None)
            if callable(destroy):
                destroy()
            return {}
        if operation == 'validate':
            data = path.read_bytes()
            if not 0 < len(data) <= 2 * 1024 * 1024:
                raise ValueError('请选择非空且不超过 2 MB 的 .py 文件')
            tree = ast.parse(data, filename=path.name)
            compile(tree, path.name, 'exec')
            if not any(isinstance(node, ast.ClassDef) and node.name == 'Spider'
                       for node in tree.body):
                raise ValueError('文件中没有 TVBox Spider 类')
            return {}

        spider = self.load(identity, path)
        method = getattr(spider, METHODS[operation], None)
        if operation == 'recommend' and not callable(method):
            return {'list': []}
        args = request.get('args', [])
        if operation in ('search', 'player'):
            signature = inspect.signature(method)
            try:
                signature.bind(*args)
            except TypeError:
                if operation == 'search' and len(args) == 2:
                    parameters = list(signature.parameters.values())
                    page = parameters[2] if len(parameters) >= 3 else None
                    args = [*args, '1' if page and page.annotation in (str, 'str') else 1]
                else:
                    args = args[:2]
        result = method(*args)
        if isinstance(result, str):
            if operation == 'player' and result.lstrip().startswith(('http://', 'https://', '//')):
                return {'url': result}
            result = json.loads(result)
        if operation == 'player' and isinstance(result, list):
            return {'urls': result}
        if not isinstance(result, dict):
            raise ValueError('站源返回格式错误，应为 JSON 对象')
        return result

    def reply(self, request):
        identity = request['id']
        try:
            result = json.dumps({'id': identity, 'result': self.invoke(request)},
                                ensure_ascii=False, allow_nan=False).encode('utf-8')
            if len(result) > 8 * 1024 * 1024:
                raise ValueError('站源返回内容过大')
            return result
        except ModuleNotFoundError as error:
            message = f'站源缺少 Python 依赖：{error.name}'
        except BaseException as error:
            message = str(error) or type(error).__name__
        return json.dumps({'id': identity, 'error': message[:500]},
                          ensure_ascii=False).encode('utf-8')


def start():
    import dart_bridge

    port = int(os.environ['DTV_TVBOX_PORT'])
    try:
        host = SpiderHost(os.environ['DTV_TVBOX_SOURCES'])
        requests = SpiderQueue(lambda request: dart_bridge.send_bytes(port, host.reply(request)))

        def enqueue(payload):
            try:
                request = json.loads(payload)
                if not isinstance(request.get('id'), int):
                    return
            except (UnicodeError, ValueError, AttributeError):
                return
            try:
                requests.put(request)
            except Full:
                reply = {'id': request['id'], 'error': '站源任务较多，请稍后重试'}
                dart_bridge.send_bytes(port, json.dumps(reply).encode('utf-8'))

        # Serious Python supplies the app directory on sys.path. Its embedded
        # entry point is evaluated in __main__ without defining __file__.
        requests.start_search_workers()
        requests.start_interactive_workers()
        dart_bridge.set_enqueue_handler_func(port, enqueue)
        dart_bridge.send_bytes(port, b'{"ready":true}')
        requests.run()
    except Exception as error:
        message = str(error) or type(error).__name__
        dart_bridge.send_bytes(port, json.dumps({'runtimeError': message[:500]}).encode('utf-8'))
        raise


if __name__ == '__main__':
    start()
