import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';

import '../services/media_server_service.dart';
import '../services/qr_input_service.dart';
import '../widgets/cover_image.dart';
import '../widgets/enhanced_source_ui.dart';
import '../widgets/friendly_error.dart';
import '../widgets/qr_input_panel.dart';
import 'play.dart';

String _serverError(Object error) {
  if (error is DioException) {
    final status = error.response?.statusCode;
    if (status == 401 || status == 403) return '账号或密码不正确，或没有访问权限';
    if (status == 404) return '服务器地址不正确（404），请检查地址和端口';
    return friendlyError(error, fallback: '连接服务器失败，请检查地址、端口和网络');
  }
  return friendlyError(error, fallback: '连接服务器失败，请检查地址、端口和网络');
}

Future<MediaServer?> _editServerDialog(
  BuildContext context, {
  required String title,
  MediaServer? existing,
}) {
  final name = TextEditingController(text: existing?.name ?? '');
  final url = TextEditingController(text: existing?.baseUrl ?? '');
  final username = TextEditingController(text: existing?.username ?? '');
  final password = TextEditingController(text: existing?.password ?? '');
  return showDialog<MediaServer>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: '名称（可选）'),
            ),
            TextField(
              controller: url,
              decoration: const InputDecoration(
                labelText: '服务器地址',
                hintText: 'http://192.168.1.10:8096',
              ),
            ),
            TextField(
              controller: username,
              decoration: const InputDecoration(labelText: '用户名'),
            ),
            TextField(
              controller: password,
              obscureText: true,
              decoration: const InputDecoration(labelText: '密码'),
            ),
            const SizedBox(height: 12),
            QrInputButton(
              title: '扫码填写服务器信息',
              fields: const [
                QrFormField(key: 'name', label: '名称（可选）'),
                QrFormField(key: 'url', label: '服务器地址', required: true),
                QrFormField(key: 'username', label: '用户名'),
                QrFormField(key: 'password', label: '密码'),
              ],
              onValues: (values) {
                name.text = values['name'] ?? '';
                url.text = values['url'] ?? '';
                username.text = values['username'] ?? '';
                password.text = values['password'] ?? '';
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (url.text.trim().isEmpty) return;
            Navigator.pop(
              dialogContext,
              MediaServer(
                id: existing?.id ?? '',
                name: name.text.trim(),
                baseUrl: url.text.trim(),
                username: username.text.trim(),
                password: password.text,
                enabled: existing?.enabled ?? true,
              ),
            );
          },
          child: const Text('保存'),
        ),
      ],
    ),
  );
}

class _ServerListPage extends ConsumerWidget {
  const _ServerListPage({
    required this.title,
    required this.description,
    required this.icon,
    required this.palette,
    required this.servers,
    required this.store,
    required this.open,
  });

  final String title;
  final String description;
  final IconData icon;
  final SourcePalette palette;
  final AsyncValue<List<MediaServer>> servers;
  final MediaServerStore store;
  final void Function(BuildContext, MediaServer) open;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SourcePageShell(
      title: title,
      palette: palette,
      body: servers.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text(_serverError(error))),
        data: (list) => ListView(
          padding: const EdgeInsets.all(20),
          children: [
            SourceIntro(
              title: title,
              description: description,
              icon: icon,
              palette: palette,
              count: list.length,
              enabled: list.where((s) => s.enabled).length,
              actions: [
                FilledButton.icon(
                  onPressed: () async {
                    final draft = await _editServerDialog(
                      context,
                      title: '添加$title',
                    );
                    if (draft == null) return;
                    await store.add(
                      name: draft.name,
                      baseUrl: draft.baseUrl,
                      username: draft.username,
                      password: draft.password,
                    );
                  },
                  icon: const Icon(LucideIcons.plus),
                  label: const Text('添加服务器'),
                ),
              ],
            ),
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('还没有服务器，点「添加服务器」填入地址和账号。'),
              ),
            for (final server in list)
              Card(
                child: SourceListTile(
                  leading: SourceIcon(icon: icon, palette: palette),
                  title: Text(server.name),
                  subtitle: Text(
                    '${server.baseUrl}\n${server.username}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: server.enabled ? () => open(context, server) : null,
                  actions: [
                    Switch(
                      value: server.enabled,
                      onChanged: (value) =>
                          store.update(server.copyWith(enabled: value)),
                    ),
                    IconButton(
                      icon: const Icon(LucideIcons.pencil),
                      tooltip: '编辑',
                      onPressed: () async {
                        final edited = await _editServerDialog(
                          context,
                          title: '编辑$title',
                          existing: server,
                        );
                        if (edited != null) await store.update(edited);
                      },
                    ),
                    IconButton(
                      icon: const Icon(LucideIcons.trash2),
                      tooltip: '删除',
                      onPressed: () => store.remove(server.id),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class WebDavSourcesPage extends ConsumerWidget {
  const WebDavSourcesPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => _ServerListPage(
    title: 'WebDAV',
    description: '登录你服务器上的 WebDAV，浏览并播放里面的影视、照片和音乐。',
    icon: LucideIcons.folderOpen,
    palette: SourcePalette.webdav,
    servers: ref.watch(webDavServersProvider),
    store: ref.watch(webDavStoreProvider),
    open: (context, server) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _WebDavBrowsePage(server: server),
      ),
    ),
  );
}

class EmbySourcesPage extends ConsumerWidget {
  const EmbySourcesPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => _ServerListPage(
    title: 'Emby',
    description: '登录你的 Emby 服务器，浏览影音库并播放电影、剧集。',
    icon: LucideIcons.clapperboard,
    palette: SourcePalette.emby,
    servers: ref.watch(embyServersProvider),
    store: ref.watch(embyStoreProvider),
    open: (context, server) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => _EmbyBrowsePage(server: server)),
    ),
  );
}

// ------------------------------------------------------------------ WebDAV

class _WebDavBrowsePage extends StatefulWidget {
  const _WebDavBrowsePage({required this.server, this.url, this.title});
  final MediaServer server;
  final String? url;
  final String? title;
  @override
  State<_WebDavBrowsePage> createState() => _WebDavBrowsePageState();
}

class _WebDavBrowsePageState extends State<_WebDavBrowsePage> {
  late final _client = WebDavClient(widget.server);
  late Future<List<DavEntry>> _future = _client.list(widget.url);

  void _retry() => setState(() => _future = _client.list(widget.url));

  void _open(DavEntry entry) {
    switch (entry.kind) {
      case DavKind.directory:
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => _WebDavBrowsePage(
              server: widget.server,
              url: entry.href,
              title: entry.name,
            ),
          ),
        );
      case DavKind.video:
      case DavKind.audio:
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PlayPage(
              videoUrl: entry.href,
              title: entry.name,
              isLive: false,
              httpHeaders: _client.authHeaders,
            ),
          ),
        );
      case DavKind.image:
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              appBar: AppBar(title: Text(entry.name)),
              body: Center(
                child: InteractiveViewer(
                  child: Image.network(
                    entry.href,
                    headers: _client.authHeaders,
                    errorBuilder: (_, _, _) => const Text('图片加载失败，请检查网络后重试'),
                  ),
                ),
              ),
            ),
          ),
        );
      case DavKind.other:
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('暂不支持播放这种文件')));
    }
  }

  IconData _icon(DavEntry entry) => switch (entry.kind) {
    DavKind.directory => LucideIcons.folder,
    DavKind.video => LucideIcons.film,
    DavKind.audio => LucideIcons.music,
    DavKind.image => LucideIcons.image,
    DavKind.other => LucideIcons.file,
  };

  @override
  Widget build(BuildContext context) {
    return SourcePageShell(
      title: widget.title ?? widget.server.name,
      palette: SourcePalette.webdav,
      body: FutureBuilder<List<DavEntry>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _ErrorRetry(
              message: _serverError(snapshot.error!),
              onRetry: _retry,
            );
          }
          final entries = snapshot.data ?? const [];
          if (entries.isEmpty) {
            return const Center(child: Text('这个文件夹是空的'));
          }
          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final entry = entries[index];
              return Card(
                child: ListTile(
                  leading: Icon(_icon(entry)),
                  title: Text(entry.name),
                  subtitle: entry.size == null
                      ? null
                      : Text(_formatSize(entry.size!)),
                  trailing: entry.isDirectory
                      ? const Icon(LucideIcons.chevronRight)
                      : null,
                  onTap: () => _open(entry),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

String _formatSize(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }
  if (bytes >= 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '$bytes B';
}

class _ErrorRetry extends StatelessWidget {
  const _ErrorRetry({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(message, textAlign: TextAlign.center),
        const SizedBox(height: 16),
        FilledButton(onPressed: onRetry, child: const Text('重试')),
      ],
    ),
  );
}

// -------------------------------------------------------------------- Emby

class _EmbyBrowsePage extends StatefulWidget {
  const _EmbyBrowsePage({required this.server, this.item, this.client});
  final MediaServer server;
  final EmbyItem? item;
  final EmbyClient? client;
  @override
  State<_EmbyBrowsePage> createState() => _EmbyBrowsePageState();
}

class _EmbyBrowsePageState extends State<_EmbyBrowsePage> {
  late final _client = widget.client ?? EmbyClient(widget.server);
  late Future<List<EmbyItem>> _future = _load();
  final _searchController = TextEditingController();

  Future<List<EmbyItem>> _load() {
    final item = widget.item;
    if (item == null) return _client.views();
    if (item.type == 'Series') return _client.seasons(item.id);
    if (item.type == 'Season') {
      // Season items carry SeriesId in real servers; children() on the
      // season id also returns its episodes on Emby/Jellyfin.
      return _client.children(item.id);
    }
    return _client.children(item.id);
  }

  void _retry() => setState(() => _future = _load());

  Future<void> _open(EmbyItem item) async {
    if (item.isPlayable) {
      try {
        final url = await _client.playbackUrl(item);
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PlayPage(
              videoUrl: url,
              title: item.name,
              isLive: false,
              httpHeaders: _client.playbackHeaders,
            ),
          ),
        );
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(_serverError(error))));
        }
      }
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            _EmbyBrowsePage(server: widget.server, item: item, client: _client),
      ),
    );
  }

  void _search() {
    final term = _searchController.text.trim();
    if (term.isEmpty) return;
    setState(() => _future = _client.search(term));
  }

  @override
  Widget build(BuildContext context) {
    return SourcePageShell(
      title: widget.item?.name ?? widget.server.name,
      palette: SourcePalette.emby,
      body: Column(
        children: [
          if (widget.item == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      decoration: const InputDecoration(
                        hintText: '搜索 Emby 影音库',
                        prefixIcon: Icon(LucideIcons.search),
                      ),
                      onSubmitted: (_) => _search(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: _search, child: const Text('搜索')),
                ],
              ),
            ),
          Expanded(
            child: FutureBuilder<List<EmbyItem>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return _ErrorRetry(
                    message: _serverError(snapshot.error!),
                    onRetry: _retry,
                  );
                }
                final items = snapshot.data ?? const [];
                if (items.isEmpty) return const Center(child: Text('这里还没有内容'));
                return GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 180,
                    childAspectRatio: 0.62,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    return InkWell(
                      onTap: () => _open(item),
                      borderRadius: BorderRadius.circular(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: item.imageUrl == null
                                  ? const ColoredBox(
                                      color: Color(0xFF22303C),
                                      child: Icon(
                                        LucideIcons.clapperboard,
                                        size: 40,
                                        color: Colors.white54,
                                      ),
                                    )
                                  : CoverImage(
                                      imageUrl: item.imageUrl!,
                                      aspectRatio: 2 / 3,
                                    ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            item.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if (item.productionYear != null)
                            Text(
                              '${item.productionYear}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
