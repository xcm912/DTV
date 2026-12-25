import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../services/catpaw_service.dart';
import '../widgets/enhanced_source_ui.dart';
import '../widgets/friendly_error.dart';
import '../widgets/qr_input_panel.dart';
import '../widgets/tv_file_import.dart';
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
          () => _error = friendlyError(error, fallback: '猫爪源操作失败，请稍后重试'),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _import() => _change(() async {
    // TV: in-app file browser (system picker crashes boxes without a
    // file manager); elsewhere the system picker, failures readable.
    final files = await pickImportFiles(
      context,
      ref,
      extensions: const ['js'],
      maxBytes: CatPawService.maxScriptSize,
      multiple: true,
      title: '导入猫爪 JS 源',
    );
    final errors = <String>[];
    for (final file in files) {
      if (!mounted) return;
      try {
        await ref.read(catPawServiceProvider).add(file.name, file.bytes);
      } catch (error) {
        errors.add(
          '${file.name}：${friendlyError(error, fallback: '导入失败')}',
        );
      }
    }
    if (errors.isNotEmpty) throw FormatException(errors.join('\n'));
  });

  void _addOnline() {
    final nameController = TextEditingController();
    final urlController = TextEditingController();
    String? error;
    var saving = false;
    Future<String?> submit(String name, String url) async {
      try {
        await ref
            .read(catPawServiceProvider)
            .addOnline(url, name: name.isEmpty ? null : name);
        return null;
      } catch (failure) {
        return failure is FormatException ? failure.message : '$failure';
      }
    }

    showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('在线添加猫爪源'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: urlController,
                  decoration: InputDecoration(
                    labelText: 'JS 在线接口链接',
                    hintText: 'https://…/source.js',
                    errorText: error,
                  ),
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(labelText: '名称（可选）'),
                  maxLength: 80,
                ),
                const SizedBox(height: 4),
                Text(
                  '只导入你信任的源：在线 JS 文件会在本机运行。添加后可在源菜单里一键更新。',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    QrInputPanel(
                      title: '在线添加猫爪源',
                      fields: const [
                        QrFormField(
                          key: 'url',
                          label: 'JS 在线接口链接',
                          hint: 'https://…/source.js',
                          required: true,
                        ),
                        QrFormField(
                          key: 'name',
                          label: '名称（可选）',
                          maxLength: 80,
                        ),
                      ],
                      onSubmit: (values) async {
                        final failure = await submit(
                          values['name'] ?? '',
                          values['url'] ?? '',
                        );
                        if (failure == null && mounted) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(
                              content: Text('已通过手机扫码添加在线猫爪源'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                          Future<void>.delayed(
                            const Duration(milliseconds: 400),
                            () {
                              if (context.mounted) Navigator.pop(context);
                            },
                          );
                        }
                        return failure;
                      },
                      onSuccess: () {},
                    ),
                    const SizedBox(width: 16),
                    const Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          '遥控器输入不方便？\n用手机扫左侧二维码，在手机上粘贴在线接口链接，点添加后这里会自动下载并导入。',
                          style: TextStyle(fontSize: 13, height: 1.6),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      setDialogState(() {
                        saving = true;
                        error = null;
                      });
                      final failure = await submit(
                        nameController.text.trim(),
                        urlController.text.trim(),
                      );
                      if (!context.mounted) return;
                      if (failure == null) {
                        Navigator.pop(context);
                      } else {
                        setDialogState(() {
                          saving = false;
                          error = failure;
                        });
                      }
                    },
              child: Text(saving ? '下载中…' : '添加'),
            ),
          ],
        ),
      ),
    );
  }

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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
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
                fields: [
                  QrFormField(
                    key: 'text',
                    label: configuration ? '源配置 JSON' : '名称',
                    required: true,
                    maxLength: configuration ? 65536 : 80,
                  ),
                ],
                onValues: (values) =>
                    Navigator.pop(context, values['text'] ?? ''),
              ),
            ],
          ),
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
              OutlinedButton.icon(
                onPressed: _saving || !CatPawService.supported
                    ? null
                    : _addOnline,
                icon: const Icon(LucideIcons.globe),
                label: const Text('在线添加'),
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
            error: (error, _) => [Text(friendlyError(error, fallback: '无法读取猫爪源'))],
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
                            source.onlineUrl == null
                                ? source.filename
                                : '${source.filename} · 在线接口',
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
                                  case 'update':
                                    _change(
                                      () => ref
                                          .read(catPawServiceProvider)
                                          .updateOnline(source),
                                    );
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
                                if (source.onlineUrl != null)
                                  const PopupMenuItem(
                                    value: 'update',
                                    child: Text('更新在线源'),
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
