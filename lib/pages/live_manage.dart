import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../services/config_service.dart';
import '../models/live.dart';
import '../widgets/zen_ui.dart';
import '../widgets/edit_dialog.dart';
import '../widgets/qr_input_panel.dart';
import '../services/live_service.dart';
import '../services/qr_input_service.dart';

class LiveManagePage extends ConsumerStatefulWidget {
  const LiveManagePage({super.key});

  @override
  ConsumerState<LiveManagePage> createState() => _LiveManagePageState();
}

class _LiveManagePageState extends ConsumerState<LiveManagePage> {
  List<LiveSource> _sources = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() async {
    final sources = await ref.read(configServiceProvider).getLiveSourcesAll();
    if (mounted) setState(() => _sources = sources);
  }

  Future<void> _showSourceDialog({LiveSource? source, int? index}) async {
    final form = GlobalKey<FormState>();
    var name = source?.name ?? '';
    var url = source?.url ?? '';
    var ua = source?.ua ?? '';
    var referer = source?.referer ?? '';
    var epg = source?.epg ?? '';
    String? checkUrl(String? input, {bool required = false}) {
      final value = input?.trim() ?? '';
      if (value.isEmpty) return required ? '请输入链接' : null;
      if (isBuiltinLiveUrl(value)) return null;
      final uri = Uri.tryParse(value);
      return uri != null &&
              (uri.scheme == 'http' || uri.scheme == 'https') &&
              uri.host.isNotEmpty
          ? null
          : '请输入有效的 HTTP 或 HTTPS 链接';
    }

    final saved = await showDialog<LiveSource>(
      context: context,
      builder: (context) => SingleChildScrollView(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: EditDialog(
          title: Text(
            source == null ? '添加直播源' : '编辑直播源',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: name,
                  onChanged: (value) => name = value,
                  decoration: InputDecoration(
                    labelText: '源名称',
                    filled: true,
                    fillColor: Theme.of(
                      context,
                    ).colorScheme.onSurface.withValues(alpha: 0.05),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  initialValue: url,
                  onChanged: (value) => url = value,
                  keyboardType: TextInputType.url,
                  validator: (value) => checkUrl(value, required: true),
                  decoration: InputDecoration(
                    labelText: '直播链接（M3U / TXT）',
                    filled: true,
                    fillColor: Theme.of(
                      context,
                    ).colorScheme.onSurface.withValues(alpha: 0.05),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                QrInputButton(
                  title: '扫码添加直播源',
                  fields: const [
                    QrFormField(key: 'name', label: '源名称'),
                    QrFormField(
                      key: 'url',
                      label: '直播链接（M3U / TXT）',
                      required: true,
                    ),
                    QrFormField(key: 'ua', label: 'User-Agent（可选）'),
                    QrFormField(key: 'referer', label: 'Referer（可选）'),
                    QrFormField(key: 'epg', label: 'EPG 地址（可选）'),
                  ],
                  onValues: (values) {
                    name = values['name'] ?? name;
                    url = values['url'] ?? url;
                    ua = values['ua'] ?? ua;
                    referer = values['referer'] ?? referer;
                    epg = values['epg'] ?? epg;
                    if (checkUrl(url, required: true) == null &&
                        checkUrl(epg) == null) {
                      Navigator.pop(
                        context,
                        LiveSource(
                          key:
                              source?.key ??
                              DateTime.now().millisecondsSinceEpoch.toString(),
                          name: name.trim().isEmpty ? '新直播源' : name.trim(),
                          url: isBuiltinLiveUrl(url)
                              ? builtinLiveUrl
                              : url.trim(),
                          ua: ua.trim().isEmpty ? null : ua.trim(),
                          referer: referer.trim().isEmpty
                              ? null
                              : referer.trim(),
                          epg: epg.trim().isNotEmpty
                              ? epg.trim()
                              : isBuiltinLiveUrl(url)
                              ? builtinLiveEpg
                              : null,
                          from: source?.from ?? 'custom',
                          disabled: source?.disabled ?? false,
                          subscriptionId: source?.subscriptionId,
                        ),
                      );
                    }
                  },
                ),
                const SizedBox(height: 12),
                ExpansionTile(
                  initiallyExpanded:
                      ua.isNotEmpty || referer.isNotEmpty || epg.isNotEmpty,
                  maintainState: true,
                  tilePadding: EdgeInsets.zero,
                  title: const Text('请求标识与节目单'),
                  children: [
                    TextFormField(
                      initialValue: ua,
                      onChanged: (value) => ua = value,
                      decoration: const InputDecoration(
                        labelText: 'User-Agent',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      initialValue: referer,
                      onChanged: (value) => referer = value,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(labelText: 'Referer'),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      initialValue: epg,
                      onChanged: (value) => epg = value,
                      keyboardType: TextInputType.url,
                      validator: checkUrl,
                      decoration: const InputDecoration(
                        labelText: 'EPG 地址',
                        hintText: 'XMLTV（.xml 或 .xml.gz）',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            ZenButton(
              isSecondary: true,
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            ZenButton(
              onPressed: () {
                if (form.currentState?.validate() != true ||
                    checkUrl(epg) != null)
                  return;
                Navigator.pop(
                  context,
                  LiveSource(
                    key:
                        source?.key ??
                        DateTime.now().millisecondsSinceEpoch.toString(),
                    name: name.trim().isEmpty ? '新直播源' : name.trim(),
                    url: isBuiltinLiveUrl(url) ? builtinLiveUrl : url.trim(),
                    ua: ua.trim().isEmpty ? null : ua.trim(),
                    referer: referer.trim().isEmpty ? null : referer.trim(),
                    epg: epg.trim().isNotEmpty
                        ? epg.trim()
                        : isBuiltinLiveUrl(url)
                        ? builtinLiveEpg
                        : null,
                    from: source?.from ?? 'custom',
                    disabled: source?.disabled ?? false,
                    subscriptionId: source?.subscriptionId,
                  ),
                );
              },
              child: Text(source == null ? '添加' : '保存'),
            ),
          ],
        ),
      ),
    );
    if (saved == null || !mounted) return;
    final updated = [..._sources];
    if (index == null) {
      updated.add(saved);
    } else {
      updated[index] = saved;
    }
    await ref.read(configServiceProvider).saveLiveSources(updated);
    // A source the user just added/edited is the one they want to
    // watch: make it the one the live page opens (it used to open
    // the first source, so a new source looked empty).
    await ref.read(configServiceProvider).setSelectedLiveSourceKey(saved.key);
    if (mounted) setState(() => _sources = updated);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isPC = MediaQuery.of(context).size.width > 800;
    final horizontalPadding = isPC ? 48.0 : 24.0;

    return ZenScaffold(
      tvFirstFocus: true,
      body: CustomScrollView(
        slivers: [
          ZenSliverAppBar(
            title: '直播源管理',
            subtitle: '管理直播订阅链接（支持 M3U / TXT）',
            actions: [
              IconButton(
                onPressed: () => _showSourceDialog(),
                icon: const Icon(LucideIcons.plusCircle, size: 20),
              ),
            ],
          ),

          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              4,
              horizontalPadding,
              16,
            ),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate((context, index) {
                final source = _sources[index];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ZenGlassContainer(
                    borderRadius: 20,
                    blur: 10,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 8,
                      ),
                      leading: Icon(
                        LucideIcons.tv,
                        color: theme.colorScheme.primary.withValues(alpha: 0.5),
                      ),
                      title: Text(
                        source.name,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        source.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: theme.colorScheme.secondary,
                          fontSize: 12,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(LucideIcons.edit3, size: 18),
                            onPressed: () =>
                                _showSourceDialog(source: source, index: index),
                          ),
                          IconButton(
                            icon: const Icon(
                              LucideIcons.trash2,
                              size: 18,
                              color: Colors.redAccent,
                            ),
                            onPressed: () async {
                              final confirm = await showDialog<bool>(
                                context: context,
                                builder: (context) => EditDialog(
                                  title: const Text('确认删除'),
                                  content: Text('确定要删除直播源 "${source.name}" 吗？'),
                                  actions: [
                                    ZenButton(
                                      isSecondary: true,
                                      onPressed: () =>
                                          Navigator.pop(context, false),
                                      child: const Text('取消'),
                                    ),
                                    ZenButton(
                                      backgroundColor: Colors.redAccent,
                                      onPressed: () =>
                                          Navigator.pop(context, true),
                                      child: const Text('删除'),
                                    ),
                                  ],
                                ),
                              );
                              if (confirm == true) {
                                _sources.removeAt(index);
                                await ref
                                    .read(configServiceProvider)
                                    .saveLiveSources(_sources);
                                _load();
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }, childCount: _sources.length),
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 100)),
        ],
      ),
    );
  }
}
