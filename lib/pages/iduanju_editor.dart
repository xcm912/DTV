import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart' as mobile;
import 'package:webview_windows/webview_windows.dart' as desktop;

import '../services/iduanju_service.dart';
import '../services/iduanju_session.dart';
import '../services/web_source_discovery.dart' show createWebSourceController;

const _cookieChannel = MethodChannel('dtv/iduanju_cookies');
const _json = JsonEncoder.withIndent('  ');

class IduanJuEditorPage extends StatefulWidget {
  const IduanJuEditorPage({
    super.key,
    required this.plugin,
    required this.service,
  });
  final IduanJuPlugin plugin;
  final IduanJuService service;
  @override
  State<IduanJuEditorPage> createState() => _IduanJuEditorPageState();
}

class _IduanJuEditorPageState extends State<IduanJuEditorPage> {
  final _http = TextEditingController();
  final _media = TextEditingController();
  final _settings = TextEditingController();
  final _state = TextEditingController();
  final _cookies = TextEditingController();
  final _agent = TextEditingController();
  final _login = TextEditingController();
  bool _busy = true;
  String? _error;
  IduanJuObject _options = {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final data = await widget.service.options(widget.plugin.id);
      final storage = await widget.service.storage(widget.plugin.id);
      if (!mounted) return;
      _options = data;
      _http.text =
          ((data['http'] ?? widget.plugin.permissions['http']) as List? ?? [])
              .join('\n');
      _media.text =
          ((data['media'] ??
                          widget.plugin.permissions['media'] ??
                          widget.plugin.permissions['http'])
                      as List? ??
                  [])
              .join('\n');
      _settings.text = _json.convert(
        data['settings'] ??
            {
              for (final row in idjRows(widget.plugin.manifest['settings']))
                idjText(row['key']): row['default'],
            },
      );
      _state.text = _json.convert(storage);
      _cookies.text = _json.convert(data['cookies'] ?? []);
      _agent.text = idjText(data['userAgent']);
      _login.text = idjText(data['loginUrl']);
    } catch (error) {
      _error = _message(error);
    }
    if (mounted) setState(() => _busy = false);
  }

  String _message(Object e) => e is FormatException ? e.message : '操作失败：$e';
  List<String> _domains(TextEditingController c) => c.text
      .split(RegExp(r'[\s,，]+'))
      .map((s) => s.trim().toLowerCase())
      .where((s) => s.isNotEmpty)
      .toSet()
      .toList();
  IduanJuObject _object(String text) {
    final value = jsonDecode(text);
    if (value is! Map<String, dynamic>) {
      throw const FormatException('设置和私有存储必须是 JSON 对象');
    }
    return value;
  }

  Future<void> _save() async {
    final settings = _object(_settings.text);
    final storage = _object(_state.text);
    if (utf8.encode(jsonEncode(storage)).length > 1024 * 1024) {
      throw const FormatException('插件私有存储不能超过 1 MB');
    }
    final cookies = jsonDecode(_cookies.text);
    if (cookies is! List) throw const FormatException('Cookie 必须是 JSON 数组');
    final data = {
      ..._options,
      'http': _domains(_http),
      'media': _domains(_media),
      'settings': settings,
      'cookies': cookies,
      'userAgent': _agent.text.trim(),
      'loginUrl': _login.text.trim(),
    };
    await widget.service.saveOptions(widget.plugin, data);
    await widget.service.saveStorage(widget.plugin.id, storage);
    _options = await widget.service.options(widget.plugin.id);
    if (mounted) _login.text = idjText(_options['loginUrl']);
  }

  Future<void> _run(Future<void> Function() task) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await task();
    } catch (error) {
      if (mounted) _error = _message(error);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _verify() async {
    await _save();
    if (!mounted) return;
    final plugin = await widget.service.configured(widget.plugin);
    if (!mounted) return;
    var address = _login.text.trim();
    if (address.isEmpty) {
      final host = _domains(
        _http,
      ).where((d) => !d.startsWith('*.')).firstOrNull;
      if (host != null) address = 'https://$host/';
    }
    final uri = Uri.tryParse(address);
    if (uri == null || !plugin.allows(uri)) {
      throw const FormatException('请先填写已授权域名的验证页地址');
    }
    final result = await Navigator.of(context).push<IduanJuObject>(
      MaterialPageRoute(
        builder: (_) => _VerificationPage(
          plugin: plugin,
          address: uri,
          userAgent: _agent.text.trim(),
        ),
      ),
    );
    if (result == null) return;
    final data = await widget.service.options(plugin.id);
    final rows = IduanJuSession([
      ...idjRows(data['cookies']),
      ...idjRows(result['cookies']),
    ]).cookies;
    data['cookies'] = rows;
    data['userAgent'] = result['userAgent'];
    await widget.service.saveOptions(plugin, data);
    if (!mounted) return;
    _options = data;
    _cookies.text = _json.convert(rows);
    _agent.text = idjText(data['userAgent']);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('验证会话已保存，返回站源后重试')));
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清除 Cookie 与存储'),
        content: const Text('将退出此插件的网页登录，并清除插件私有数据。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final address = _login.text;
    final plugin = await widget.service.configured(widget.plugin);
    await widget.service.clearData(plugin);
    if (mounted) {
      _options.remove('cookies');
      _state.text = '{}';
      _cookies.text = '[]';
    }
    try {
      await _clearBrowser(plugin, address);
    } catch (error) {
      throw FormatException('插件数据已清除，网页会话清理失败：${_message(error)}');
    }
  }

  Widget _field(
    String title,
    TextEditingController controller, {
    int lines = 1,
    String? hint,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: TextField(
      controller: controller,
      enabled: !_busy,
      minLines: lines,
      maxLines: lines == 1 ? 1 : 10,
      decoration: InputDecoration(
        labelText: title,
        helperText: hint,
        helperMaxLines: 3,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('编辑 · ${widget.plugin.name}'),
      actions: [
        TextButton(
          onPressed: _busy
              ? null
              : () => _run(() async {
                  await _save();
                  if (mounted) Navigator.pop(this.context);
                }),
          child: const Text('保存'),
        ),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 850),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              '${widget.plugin.type} · ${widget.plugin.version}\n作者：${idjText(widget.plugin.manifest['author'])}\n'
              '来源：${idjText(widget.plugin.manifest['_dtvSource']).isEmpty ? '本地或先前导入' : widget.plugin.manifest['_dtvSource']}',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 16),
            _field(
              '可访问的网络域名',
              _http,
              lines: 3,
              hint: '每行一个，例如 example.com 或 *.example.com。站点更换域名时，在此增加授权。',
            ),
            _field('可访问的媒体域名', _media, lines: 3),
            _field(
              '验证 / 网页登录地址',
              _login,
              hint: '留空使用首个已授权的具体域名。完成验证后点击“保存会话”。',
            ),
            FilledButton.icon(
              onPressed: _busy ? null : () => _run(_verify),
              icon: const Icon(Icons.verified_user_outlined),
              label: const Text('打开验证 / 网页登录页'),
            ),
            _field('User-Agent（留空使用默认值）', _agent),
            _field('插件设置（JSON）', _settings, lines: 3),
            ExpansionTile(
              title: const Text('Cookie 与私有存储'),
              children: [
                _field('Cookie（JSON 数组）', _cookies, lines: 4),
                _field('插件私有存储（JSON）', _state, lines: 4),
              ],
            ),
            ListTile(
              leading: const Icon(Icons.delete_sweep_outlined),
              title: const Text('清除 Cookie 与存储'),
              onTap: _busy ? null : () => _run(_clear),
            ),
            ListTile(
              leading: const Icon(Icons.receipt_long_outlined),
              title: const Text('运行日志'),
              onTap: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('运行日志'),
                  content: SizedBox(
                    width: 650,
                    child: SingleChildScrollView(
                      child: SelectableText(
                        widget.service.logs(widget.plugin.id).join('\n').isEmpty
                            ? '暂无运行日志，请先打开站源。'
                            : widget.service.logs(widget.plugin.id).join('\n'),
                      ),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('关闭'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  void dispose() {
    for (final c in [
      _http,
      _media,
      _settings,
      _state,
      _cookies,
      _agent,
      _login,
    ]) {
      c.dispose();
    }
    super.dispose();
  }
}

List<String> _domains(IduanJuPlugin plugin) =>
    ((plugin.permissions['http'] as List?) ?? []).whereType<String>().toList();
List<String> _urls(IduanJuPlugin plugin, String address) => {
  if (Uri.tryParse(address) case final uri? when plugin.allows(uri)) address,
  for (final domain in _domains(plugin))
    'https://${domain.replaceFirst('*.', '')}/',
}.toList();

bool _cookieAllowed(IduanJuPlugin plugin, Map cookie) {
  final domain = idjText(
    cookie['domain'],
  ).toLowerCase().replaceFirst(RegExp(r'^\.'), '');
  return domain.isNotEmpty &&
      _domains(plugin).any((raw) {
        final host = raw.replaceFirst('*.', '').toLowerCase();
        return host == domain ||
            host.endsWith('.$domain') ||
            raw.startsWith('*.') && domain.endsWith('.$host');
      });
}

Future<void> _clearBrowser(IduanJuPlugin plugin, String address) async {
  if (Platform.isWindows) {
    final view = desktop.WebviewController();
    await view.initialize();
    try {
      final data = await view.cookieOperation('Network.getAllCookies', {});
      for (final row in idjRows(
        data['cookies'],
      ).where((row) => _cookieAllowed(plugin, row))) {
        await view.cookieOperation('Network.deleteCookies', {
          'name': row['name'],
          'domain': row['domain'],
          'path': row['path'],
        });
      }
    } finally {
      await view.dispose();
    }
  } else if (Platform.isAndroid || Platform.isIOS) {
    await _cookieChannel.invokeMethod<void>('clearCookies', {
      'domains': _domains(plugin),
      'urls': _urls(plugin, address),
    });
  }
}

class _VerificationPage extends StatefulWidget {
  const _VerificationPage({
    required this.plugin,
    required this.address,
    required this.userAgent,
  });
  final IduanJuPlugin plugin;
  final Uri address;
  final String userAgent;
  @override
  State<_VerificationPage> createState() => _VerificationPageState();
}

class _VerificationPageState extends State<_VerificationPage> {
  mobile.WebViewController? _mobile;
  desktop.WebviewController? _desktop;
  StreamSubscription<String>? _navigation;
  Widget? _view;
  String? _error;
  bool _saving = false;
  bool _ready = false;
  late Uri _current = widget.address;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_navigation?.cancel());
    unawaited(_desktop?.dispose());
    super.dispose();
  }

  Future<void> _load() async {
    try {
      if (Platform.isWindows) {
        final view = desktop.WebviewController();
        _desktop = view;
        await view.initialize();
        if (!mounted) return;
        await view.setPopupWindowPolicy(desktop.WebviewPopupWindowPolicy.deny);
        if (widget.userAgent.isNotEmpty) {
          await view.setUserAgent(widget.userAgent);
        }
        _navigation = view.url.listen((address) {
          final uri = Uri.tryParse(address);
          if (uri != null && widget.plugin.allows(uri)) {
            _current = uri;
          }
        });
        await view.loadUrl(widget.address.toString());
        if (mounted) {
          setState(() {
            _view = desktop.Webview(view);
            _ready = true;
          });
        }
      } else if (Platform.isIOS || Platform.isAndroid) {
        final view = await createWebSourceController();
        _mobile = view;
        await view.setJavaScriptMode(mobile.JavaScriptMode.unrestricted);
        if (widget.userAgent.isNotEmpty) {
          await view.setUserAgent(widget.userAgent);
        }
        await view.setNavigationDelegate(
          mobile.NavigationDelegate(
            onNavigationRequest: (r) {
              final uri = Uri.tryParse(r.url);
              if (!r.isMainFrame) return mobile.NavigationDecision.navigate;
              if (uri != null && widget.plugin.allows(uri)) {
                _current = uri;
                return mobile.NavigationDecision.navigate;
              }
              if (mounted) setState(() => _error = '跳转域名未授权，请返回编辑域名后重试');
              return mobile.NavigationDecision.prevent;
            },
            onWebResourceError: (e) {
              if (e.isForMainFrame == true && mounted) {
                setState(() => _error = e.description);
              }
            },
          ),
        );
        await view.loadRequest(widget.address);
        if (mounted) {
          setState(() {
            _view = mobile.WebViewWidget(controller: view);
            _ready = true;
          });
        }
      } else {
        throw const FormatException('当前平台暂不支持网页登录');
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final List<dynamic> rows;
      final Object? rawAgent;
      if (_desktop case final view?) {
        rows =
            (await view.cookieOperation('Network.getAllCookies', {}))['cookies']
                as List? ??
            [];
        rawAgent = await view.executeScript('navigator.userAgent');
      } else if (_mobile case final view?) {
        rows =
            await _cookieChannel.invokeMethod<List<dynamic>>('cookies', {
              'domains': _domains(widget.plugin),
              'urls': _urls(widget.plugin, _current.toString()),
            }) ??
            [];
        rawAgent = await view.runJavaScriptReturningResult(
          'navigator.userAgent',
        );
      } else {
        return;
      }
      var agent = rawAgent?.toString() ?? '';
      if (agent.startsWith('"')) agent = jsonDecode(agent) as String;
      final cookies = rows
          .whereType<Map>()
          .where((r) => _cookieAllowed(widget.plugin, r))
          .map(
            (r) => {
              'name': r['name'],
              'value': r['value'],
              'domain': r['domain'],
              'path': r['path'],
              'secure': r['secure'] == true,
              'httpOnly': r['httpOnly'] == true,
              'hostOnly':
                  r['hostOnly'] ?? !idjText(r['domain']).startsWith('.'),
              'expires': r['expires'] ?? -1,
            },
          )
          .toList();
      if (mounted) {
        Navigator.pop(context, <String, dynamic>{
          'cookies': cookies,
          'userAgent': agent,
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = '保存验证会话失败：$error');
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('验证 · ${widget.plugin.name}'),
      actions: [
        TextButton(
          onPressed: !_ready || _saving ? null : _save,
          child: const Text('保存会话'),
        ),
      ],
    ),
    body: Column(
      children: [
        Padding(padding: const EdgeInsets.all(8), child: Text(_current.host)),
        if (_error != null)
          Padding(padding: const EdgeInsets.all(8), child: Text(_error!)),
        if (_saving || _view == null && _error == null)
          const LinearProgressIndicator(),
        if (_view != null) Expanded(child: _view!),
      ],
    ),
  );
}
