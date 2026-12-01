"""JSON requests on DTV's in-process Python bridge."""

import ast
import importlib.util
import inspect
import json
import os
from pathlib import Path
from queue import Full, Queue
import re
import sys


METHODS = {
    'home': 'homeContent', 'recommend': 'homeVideoContent',
    'category': 'categoryContent', 'search': 'searchContent',
    'detail': 'detailContent', 'player': 'playerContent',
}


class SpiderHost:
    def __init__(self, root):
        self.root = Path(root)
        self.instances = {}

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
        if operation == 'search':
            try:
                inspect.signature(method).bind(*args)
            except TypeError:
                args = args[:2]
        result = method(*args)
        if isinstance(result, str):
            result = json.loads(result)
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
        requests = Queue(maxsize=24)

        def enqueue(payload):
            try:
                request = json.loads(payload)
                if not isinstance(request.get('id'), int):
                    return
            except (UnicodeError, ValueError, AttributeError):
                return
            try:
                requests.put_nowait(request)
            except Full:
                reply = {'id': request['id'], 'error': '站源任务较多，请稍后重试'}
                dart_bridge.send_bytes(port, json.dumps(reply).encode('utf-8'))

        # Serious Python supplies the app directory on sys.path. Its embedded
        # entry point is evaluated in __main__ without defining __file__.
        dart_bridge.set_enqueue_handler_func(port, enqueue)
        dart_bridge.send_bytes(port, b'{"ready":true}')
        while True:
            dart_bridge.send_bytes(port, host.reply(requests.get()))
    except Exception as error:
        message = str(error) or type(error).__name__
        dart_bridge.send_bytes(port, json.dumps({'runtimeError': message[:500]}).encode('utf-8'))
        raise


if __name__ == '__main__':
    start()
