import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/android_tv_provider.dart';
import '../services/config_service.dart';
import '../services/tmdb_service.dart';
import '../widgets/zen_ui.dart';

/// TMDB connection settings (设置 → 数据源管理 → TMDB 设置).
///
/// Filling these in lets the TV detail page use TMDB backdrop art
/// matched by title; leaving the key empty disables TMDB and the
/// detail page keeps its poster backdrop. Defaults are built in and
/// every field can be replaced when a key/proxy stops working.
class TmdbSettingsPage extends ConsumerStatefulWidget {
  const TmdbSettingsPage({super.key});

  @override
  ConsumerState<TmdbSettingsPage> createState() => _TmdbSettingsPageState();
}

class _TmdbSettingsPageState extends ConsumerState<TmdbSettingsPage> {
  final _apiKey = TextEditingController();
  final _apiBase = TextEditingController();
  final _imageBase = TextEditingController();
  bool _loaded = false;
  // The built-in default key is never shown in plain text: the
  // field displays a star mask, read-only and not selectable, so
  // it cannot be copied from the settings UI. A key the user
  // typed themselves stays visible as entered.
  bool _builtinKey = false;
  static const _keyMask = '****************';
  bool _testingApi = false;
  bool _testingImage = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _apiKey.dispose();
    _apiBase.dispose();
    _imageBase.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final settings = await ref.read(configServiceProvider).getTmdbSettings();
    if (!mounted) return;
    setState(() {
      _builtinKey =
          settings.apiKey.isNotEmpty &&
          settings.apiKey == TmdbSettings.defaults.apiKey;
      _apiKey.text = _builtinKey ? _keyMask : settings.apiKey;
      _apiBase.text = settings.apiBase;
      _imageBase.text = settings.imageBase;
      _loaded = true;
    });
  }

  TmdbSettings get _current => TmdbSettings(
    apiKey: _builtinKey
        ? TmdbSettings.defaults.apiKey
        : _apiKey.text.trim(),
    apiBase: _apiBase.text.trim(),
    imageBase: _imageBase.text.trim(),
  );

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _testApi() async {
    setState(() => _testingApi = true);
    final result = await ref.read(tmdbServiceProvider).testApi(_current);
    if (!mounted) return;
    setState(() => _testingApi = false);
    _showMessage(result.message);
  }

  Future<void> _testImage() async {
    setState(() => _testingImage = true);
    final result = await ref.read(tmdbServiceProvider).testImage(_current);
    if (!mounted) return;
    setState(() => _testingImage = false);
    _showMessage(result.message);
  }

  Future<void> _clear() async {
    await ref.read(configServiceProvider).clearTmdbSettings();
    if (!mounted) return;
    setState(() {
      _builtinKey = true;
      _apiKey.text = _keyMask;
      _apiBase.text = TmdbSettings.defaults.apiBase;
      _imageBase.text = TmdbSettings.defaults.imageBase;
    });
    _showMessage('已恢复内置默认 TMDB 配置');
  }

  Future<void> _save() async {
    await ref.read(configServiceProvider).saveTmdbSettings(_current);
    if (!mounted) return;
    _showMessage(_current.apiKey.isEmpty ? '已保存，TMDB 背景大图已关闭' : 'TMDB 设置已保存');
  }

  Widget _field({
    required String label,
    required TextEditingController controller,
    String? hint,
    bool obscure = false,
    bool readOnly = false,
    Widget? suffix,
    VoidCallback? onTest,
    bool testing = false,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        readOnly: readOnly,
        enableInteractiveSelection: !readOnly,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          filled: true,
          fillColor: theme.colorScheme.onSurface.withValues(alpha: 0.04),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          suffixIcon: suffix ??
              (onTest == null
                  ? null
                  : TextButton(
                    onPressed: testing ? null : onTest,
                    child: Text(testing ? '测试中…' : '测试'),
                  )),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isPC =
        screenWidth > 800 ||
        isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    final horizontalPadding = isPC ? 48.0 : 24.0;
    final theme = Theme.of(context);

    return ZenScaffold(
      tvFirstFocus: true,
      body: CustomScrollView(
        slivers: [
          const ZenSliverAppBar(title: 'TMDB 设置', subtitle: '详情页背景大图与元数据'),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              16,
              horizontalPadding,
              32,
            ),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                Text(
                  '连接配置',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.secondary,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: theme.dividerColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '填入 TMDB Api Key 后，电视详情页将按片名自动匹配 TMDB，'
                        '使用大图海报作为背景。Key 留空则关闭，保持默认界面。'
                        '内置默认配置失效时，可在此替换为自己的 Key 或代理地址。',
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.5,
                          color: theme.colorScheme.secondary,
                        ),
                      ),
                      const SizedBox(height: 18),
                      if (!_loaded)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 20),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else ...[
                        _field(
                          label: _builtinKey
                              ? 'TMDB Api Key（内置）'
                              : 'TMDB Api Key',
                          controller: _apiKey,
                          hint: '留空关闭 TMDB 背景大图',
                          readOnly: _builtinKey,
                          suffix: _builtinKey
                              ? TextButton(
                                  onPressed: () => setState(() {
                                    _builtinKey = false;
                                    _apiKey.clear();
                                  }),
                                  child: const Text('更换'),
                                )
                              : null,
                        ),
                        _field(
                          label: 'API 代理地址',
                          controller: _apiBase,
                          hint: TmdbSettings.defaults.apiBase,
                          onTest: _testApi,
                          testing: _testingApi,
                        ),
                        _field(
                          label: '图片代理地址',
                          controller: _imageBase,
                          hint: TmdbSettings.defaults.imageBase,
                          onTest: _testImage,
                          testing: _testingImage,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    ZenButton(
                      isSecondary: true,
                      onPressed: _clear,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      height: 46,
                      borderRadius: 14,
                      child: const Text('清除'),
                    ),
                    const SizedBox(width: 12),
                    ZenButton(
                      onPressed: _save,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      height: 46,
                      borderRadius: 14,
                      child: const Text('保存'),
                    ),
                  ],
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
