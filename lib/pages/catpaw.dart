import 'dart:convert';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../services/catpaw_service.dart';
import '../widgets/enhanced_source_ui.dart';
import '../widgets/qr_input_panel.dart';
import '../services/qr_input_service.dart';
import 'tvbox.dart';

class CatPawSourcesPage extends ConsumerStatefulWidget {
  const CatPawSourcesPage({super.key});
  @override
  ConsumerState<CatPawSourcesPage> createState() => _CatPawSourcesPageState();
}

class _CatPawSourcesPageState extends ConsumerState<CatPawSourcesPage> {
  bool _saving = false;
  String? _error;
  Future<void> _change(Future<void> Function() action) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is FormatException
              ? error.message
              : error.toString(),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _import() => _change(() async {
    final files = await openFiles(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: '猫爪 JavaScript',
          extensions: ['js'],
          uniformTypeIdentifiers: [
            'com.netscape.javascript-source',
            'public.source-code',
            'public.plain-text',
          ],
          mimeTypes: [
            'text/javascript',
            'application/javascript',
            'text/plain',
            'application/octet-stream',
          ],
        ),
      ],
    );
    final errors = <String>[];
    for (final file in files) {
      if (!mounted) return;
      try {
        if (await file.length() > CatPawService.maxScriptSize) {
          throw const FormatException('文件不能超过 4 MB');
        }
        await ref
            .read(catPawServiceProvider)
            .add(file.name, await file.readAsBytes());
      } catch (error) {
        errors.add(
          '${file.name}：${error is FormatException ? error.message : error}',
        );
      }
    }
    if (errors.isNotEmpty) throw FormatException(errors.join('\n'));
  });
  Future<void> _edit(CatPawSource source, bool configuration) async {
    var text = configuration
        ? const JsonEncoder.withIndent('  ').convert(source.config)
        : source.name;
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(configuration ? '源配置' : '重命名'),
        content: SizedBox(
          width: 520,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextFormField(
            initialValue: text,
            minLines: configuration ? 6 : 1,
            maxLines: configuration ? 14 : 1,
            maxLength: configuration ? 65536 : 80,
            onChanged: (value) => text = value,
            decoration: InputDecoration(
              helperText: configuration
                  ? '按源要求填写 JSON，例如站点地址、Cookie、代理选项。'
                  : null,
            ),
          ),
          const SizedBox(height: 12),
          QrInputButton(
            title: configuration ? '扫码填写源配置' : '扫码填写名称',
            fields: [QrFormField(key: 'text', label: configuration ? '源配置 JSON' : '名称', required: true, maxLength: configuration ? 65536 : 80)],
            onValues: (values) => Navigator.pop(context, values['text'] ?? ''),
          ),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (result == null || !mounted) return;
    await _change(() async {
      if (configuration) {
        final config = jsonDecode(result.trim().isEmpty ? '{}' : result);
        if (config is! Map<String, dynamic>) {
          throw const FormatException('源配置必须是 JSON 对象');
        }
        await ref
            .read(catPawServiceProvider)
            .update(source.copyWith(config: config));
      } else {
        await ref
            .read(catPawServiceProvider)
            .update(source.copyWith(name: result));
      }
    });
  }

  Future<void> _delete(CatPawSource source) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除 ${source.name}？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _change(() => ref.read(catPawServiceProvider).remove(source));
    }
  }

  void _browse(CatPawSource source) => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => TvBoxBrowsePage(source: source, catPaw: true),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final sources = ref.watch(catPawSourcesProvider);
    return SourcePageShell(
      title: '猫爪js源',
      palette: SourcePalette.tvBox,
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          SourceIntro(
            title: '猫爪影视源',
            icon: LucideIcons.fileCode,
            palette: SourcePalette.tvBox,
            count: sources.value?.length,
            enabled: sources.value?.where((s) => s.enabled).length,
            description: '导入你信任的猫爪 JS 单文件源。启用后可在首页搜索，也可进入源浏览分类和播放。',
            actions: [
              FilledButton.icon(
                onPressed: _saving || !CatPawService.supported ? null : _import,
                icon: const Icon(LucideIcons.plus),
                label: const Text('导入 .js 文件'),
              ),
            ],
          ),
          if (_saving) const LinearProgressIndicator(),
          if (_error != null)
            SelectableText(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ...sources.when(
            loading: () => [const Center(child: CircularProgressIndicator())],
            error: (error, _) => [Text(error.toString())],
            data: (items) => items.isEmpty
                ? [const ListTile(title: Text('还没有猫爪 JS 源'))]
                : [
                    for (final source in items)
                      Card(
                        child: SourceListTile(
                          leading: const SourceIcon(icon: LucideIcons.fileCode),
                          title: Text(
                            source.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            source.filename,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: _saving || !source.enabled
                              ? null
                              : () => _browse(source),
                          actions: [
                            OutlinedButton(
                              onPressed: _saving || !source.enabled
                                  ? null
                                  : () => _browse(source),
                              child: const Text('进入'),
                            ),
                            PopupMenuButton<String>(
                              enabled: !_saving,
                              onSelected: (action) {
                                switch (action) {
                                  case 'rename':
                                    _edit(source, false);
                                  case 'config':
                                    _edit(source, true);
                                  case 'delete':
                                    _delete(source);
                                  default:
                                    _change(
                                      () => ref
                                          .read(catPawServiceProvider)
                                          .update(
                                            source.copyWith(
                                              enabled: !source.enabled,
                                            ),
                                          ),
                                    );
                                }
                              },
                              itemBuilder: (_) => [
                                PopupMenuItem(
                                  value: 'toggle',
                                  child: Text(source.enabled ? '停用' : '启用'),
                                ),
                                const PopupMenuItem(
                                  value: 'rename',
                                  child: Text('重命名'),
                                ),
                                const PopupMenuItem(
                                  value: 'config',
                                  child: Text('源配置'),
                                ),
                                const PopupMenuItem(
                                  value: 'delete',
                                  child: Text('删除'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
          ),
        ],
      ),
    );
  }
}
