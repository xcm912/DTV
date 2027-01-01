import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';

import '../models/site.dart';
import '../providers/android_tv_provider.dart';
import '../services/media_server_proxy.dart';
import '../services/media_server_service.dart';
import '../services/qr_input_service.dart';
import '../widgets/cover_image.dart';
import '../widgets/dav_audio_player.dart';
import '../widgets/fm_audio_player.dart';
import '../widgets/enhanced_source_ui.dart';
import '../widgets/favorite_button.dart';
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

/// A home favorite whose source/folder/item is gone or empty.
/// The home row turns this into a readable prompt with a
/// remove-favorite option instead of crashing (Jason 1.1.63).
class FavoriteUnavailable implements Exception {
  const FavoriteUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Favorite for one WebDAV series folder: reopening plays every
/// video in the folder as the episode queue (natural order).
Favorite webDavFolderFavorite(
  MediaServer server,
  String folderUrl,
  String title, {
  List<DavEntry> entries = const [],
}) {
  final videos = entries.where((e) => e.kind == DavKind.video).length;
  final images = entries.where((e) => e.kind == DavKind.image).toList();
  final poster = images
      .where(
        (e) => RegExp(
          r'poster|cover|folder|fanart',
          caseSensitive: false,
        ).hasMatch(e.name),
      )
      .firstOrNull;
  return Favorite(
    title: title,
    sourceName: server.name,
    cover: poster?.href ?? images.firstOrNull?.href ?? '',
    year: '',
    totalEpisodes: videos,
    saveTime: 0,
    searchTitle: title,
    kind: 'webdav',
    sourceId: server.id,
    itemId: folderUrl,
  );
}

/// Favorite for one Emby movie/series/season/episode. The cover
/// URL is stored without its api_key token.
Favorite embyItemFavorite(MediaServer server, EmbyItem item) => Favorite(
  title: item.name,
  sourceName: server.name,
  cover: _stripApiKey(item.imageUrl ?? ''),
  year: item.productionYear?.toString() ?? '',
  totalEpisodes: 0,
  saveTime: 0,
  searchTitle: item.name,
  kind: 'emby',
  sourceId: server.id,
  itemId: item.id,
  payload: {
    'type': item.type,
    if (item.seriesId != null) 'seriesId': item.seriesId!,
    if (item.seasonId != null) 'seasonId': item.seasonId!,
  },
);

String _stripApiKey(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.queryParameters.containsKey('api_key')) return url;
  final query = Map<String, String>.from(uri.queryParameters)
    ..remove('api_key');
  // Uri.replace(queryParameters: null) keeps the old query, so
  // rebuild without it when api_key was the only parameter.
  return Uri(
    scheme: uri.scheme,
    userInfo: uri.userInfo,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: uri.path,
    queryParameters: query.isEmpty ? null : query,
  ).toString();
}

/// Videos of a favorited WebDAV folder in natural episode
/// order (第2集 before 第10集); everything else is excluded.
List<DavEntry> davFavoriteVideos(List<DavEntry> entries) =>
    entries.where((e) => e.kind == DavKind.video).toList()
      ..sort((a, b) => naturalCompare(a.name, b.name));

/// Home favorite tap for WebDAV: list the folder fresh (signed
/// links are never stored), queue all its videos in natural
/// order and play from the first, auto-next included.
Future<void> playWebDavFavoriteFolder(
  BuildContext context,
  MediaServer server,
  Favorite favorite,
) async {
  final client = WebDavClient(server);
  final List<DavEntry> entries;
  try {
    entries = await client.list(favorite.itemId);
  } catch (error) {
    throw FavoriteUnavailable('打不开这个文件夹：${_serverError(error)}');
  }
  final videos = davFavoriteVideos(entries);
  if (videos.isEmpty) {
    throw const FavoriteUnavailable('这个文件夹里没有可播放的视频了');
  }
  Future<({Uri url, Map<String, String> headers})> resolveVideo(
    int index,
  ) async {
    final entry = videos[index];
    Uri url;
    Map<String, String> headers;
    try {
      url = await MediaServerProxy.open(
        Uri.parse(entry.href),
        client.authHeaders,
        knownLength: entry.size,
      );
      headers = const {};
    } catch (_) {
      url = Uri.parse(entry.href);
      headers = client.authHeaders;
    }
    // 139 transcoded HLS rename, same as the browse page.
    if (MediaServerProxy.isHls(url)) {
      url = url.replace(
        pathSegments: [...url.pathSegments.take(1), 'playlist.m3u8'],
      );
    }
    return (url: url, headers: headers);
  }

  await DavAudioPlayerController.instance.stop();
  final first = await resolveVideo(0);
  final diagnostic = await MediaServerProxy.probe(first.url);
  if (!context.mounted) return;
  if (diagnostic != null) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(diagnostic)));
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PlayPage(
        videoUrl: first.url.toString(),
        title: favorite.title,
        isLive: false,
        httpHeaders: first.headers,
        episodeTitles: videos.map((e) => e.name).toList(),
        initialEpisode: 0,
        resolveEpisode: resolveVideo,
        playlistLabel: '播放列表',
      ),
    ),
  );
}

/// Home favorite tap for Emby: a series plays its first season's
/// episodes as a queue, a season/episode its whole season, a
/// movie itself. Fresh playback URLs every time.
Future<void> playEmbyFavorite(
  BuildContext context,
  MediaServer server,
  Favorite favorite,
) async {
  final client = EmbyClient(server);
  final type = favorite.payload['type'] ?? '';
  try {
    var episodes = <EmbyItem>[];
    var initial = 0;
    if (type == 'Series') {
      final seasons = await client.seasons(favorite.itemId);
      if (seasons.isEmpty) {
        throw const FavoriteUnavailable('这部剧在服务器上没有季了');
      }
      episodes = await client.episodes(favorite.itemId, seasons.first.id);
    } else if (type == 'Season') {
      episodes = await client.children(favorite.itemId);
    } else if (type == 'Episode' &&
        (favorite.payload['seriesId'] ?? '').isNotEmpty &&
        (favorite.payload['seasonId'] ?? '').isNotEmpty) {
      episodes = await client.episodes(
        favorite.payload['seriesId']!,
        favorite.payload['seasonId']!,
      );
      initial = episodes.indexWhere((e) => e.id == favorite.itemId);
      if (initial < 0) initial = 0;
    }
    episodes = episodes.where((e) => e.type == 'Episode').toList()
      ..sort((a, b) {
        final bySeason = (a.parentIndexNumber ?? 0).compareTo(
          b.parentIndexNumber ?? 0,
        );
        return bySeason != 0
            ? bySeason
            : (a.indexNumber ?? 0).compareTo(b.indexNumber ?? 0);
      });
    final EmbyItem firstItem;
    if (episodes.isNotEmpty) {
      firstItem = episodes[initial];
    } else if (type == 'Movie' || type == 'Video' || type == 'Episode') {
      firstItem = EmbyItem(
        id: favorite.itemId,
        name: favorite.title,
        type: type,
      );
    } else {
      throw const FavoriteUnavailable('这个收藏在服务器上没有可播放的内容了');
    }
    final url = await client.playbackUrl(firstItem);
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayPage(
          videoUrl: url,
          title: favorite.title,
          isLive: false,
          httpHeaders: client.playbackHeaders,
          episodeTitles: episodes.map((e) => e.name).toList(),
          initialEpisode: initial,
          resolveEpisode: episodes.length > 1
              ? (index) async => (
                  url: Uri.parse(await client.playbackUrl(episodes[index])),
                  headers: client.playbackHeaders,
                )
              : null,
          playlistLabel: '播放列表',
        ),
      ),
    );
  } on FavoriteUnavailable {
    rethrow;
  } catch (error) {
    throw FavoriteUnavailable('打不开这个收藏：${_serverError(error)}');
  }
}

Future<MediaServer?> _editServerDialog(
  BuildContext context, {
  required String title,
  MediaServer? existing,
}) {
  final fields = existing?.formFields;
  final name = TextEditingController(text: existing?.name ?? '');
  final host = TextEditingController(text: fields?.host ?? '');
  final username = TextEditingController(text: existing?.username ?? '');
  final password = TextEditingController(text: existing?.password ?? '');
  final port = TextEditingController(text: fields?.port?.toString() ?? '');
  final path = TextEditingController(text: fields?.path ?? '/');
  final userAgent = TextEditingController(text: existing?.userAgent ?? '');
  var useHttps = fields?.useHttps ?? false;
  String? error;

  // Pasting a full URL into the address field splits it back into
  // the form fields (protocol/port/path), like the reference app.
  void splitPastedUrl(void Function(void Function()) setState) {
    final text = host.text.trim();
    if (!text.contains('://') && !text.contains('/')) return;
    final parts = MediaServer.splitUrl(text);
    if (parts.host.isEmpty || parts.host == text) return;
    setState(() {
      host.text = parts.host;
      useHttps = parts.useHttps;
      if (parts.port != null) port.text = '${parts.port}';
      if (parts.path != '/') path.text = parts.path;
    });
  }

  return showDialog<MediaServer>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) {
        Widget field(
          TextEditingController controller,
          String label, {
          String? hint,
          String? helper,
          bool obscure = false,
          TextInputType? keyboard,
          ValueChanged<String>? onChanged,
        }) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: controller,
            obscureText: obscure,
            keyboardType: keyboard,
            onChanged: onChanged,
            decoration: InputDecoration(
              labelText: label,
              hintText: hint,
              helperText: helper,
              border: const OutlineInputBorder(),
            ),
          ),
        );
        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  field(name, '名称', hint: '如：家里的媒体库'),
                  field(
                    host,
                    '地址',
                    hint: 'nas.example.com 或 192.168.1.10',
                    helper: '域名或 IP，端口和目录请填写在下面。',
                    onChanged: (_) => splitPastedUrl(setState),
                  ),
                  field(username, '用户名', hint: '匿名访问时可留空'),
                  field(password, '密码', hint: '服务器密码', obscure: true),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('HTTPS'),
                    subtitle: Text(
                      useHttps ? '已开启 · 使用 HTTPS' : '已关闭 · 使用 HTTP',
                    ),
                    value: useHttps,
                    onChanged: (value) => setState(() => useHttps = value),
                  ),
                  field(
                    port,
                    '端口',
                    hint: useHttps ? '443' : '80',
                    helper: '留空使用默认端口。',
                    keyboard: TextInputType.number,
                  ),
                  field(path, '路径', hint: '/', helper: '只浏览此路径及其子文件夹。'),
                  field(userAgent, 'User-Agent（可选）', hint: '留空使用默认请求标识'),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  QrInputButton(
                    title: '扫码填写服务器信息',
                    fields: [
                      const QrFormField(key: 'name', label: '名称'),
                      QrFormField(
                        key: 'host',
                        label: '地址（域名或 IP）',
                        required: true,
                        initialValue: host.text,
                      ),
                      QrFormField(
                        key: 'username',
                        label: '用户名',
                        initialValue: username.text,
                      ),
                      const QrFormField(key: 'password', label: '密码'),
                      QrFormField(
                        key: 'https',
                        label: 'HTTPS',
                        isSwitch: true,
                        initialSwitch: useHttps,
                      ),
                      QrFormField(
                        key: 'port',
                        label: '端口（留空默认）',
                        initialValue: port.text,
                      ),
                      QrFormField(
                        key: 'path',
                        label: '路径',
                        initialValue: path.text,
                      ),
                      QrFormField(
                        key: 'userAgent',
                        label: 'User-Agent（可选）',
                        initialValue: userAgent.text,
                      ),
                    ],
                    onValues: (values) {
                      setState(() {
                        name.text = values['name'] ?? '';
                        host.text = values['host'] ?? '';
                        username.text = values['username'] ?? '';
                        password.text = values['password'] ?? '';
                        useHttps = values['https'] == 'true';
                        port.text = values['port'] ?? '';
                        path.text = (values['path'] ?? '').isEmpty
                            ? '/'
                            : values['path']!;
                        userAgent.text = values['userAgent'] ?? '';
                      });
                      splitPastedUrl(setState);
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                splitPastedUrl(setState);
                final cleanHost = host.text.trim();
                final portText = port.text.trim();
                final parsedPort = portText.isEmpty
                    ? null
                    : int.tryParse(portText);
                if (cleanHost.isEmpty) {
                  setState(() => error = '请填写服务器地址（域名或 IP）');
                  return;
                }
                if (portText.isNotEmpty &&
                    (parsedPort == null ||
                        parsedPort < 1 ||
                        parsedPort > 65535)) {
                  setState(() => error = '端口不正确，应为 1–65535 的数字');
                  return;
                }
                Navigator.pop(
                  dialogContext,
                  MediaServer(
                    id: existing?.id ?? '',
                    name: name.text.trim(),
                    baseUrl: MediaServer.buildBaseUrl(
                      host: cleanHost,
                      useHttps: useHttps,
                      port: parsedPort,
                      path: path.text,
                    ),
                    username: username.text.trim(),
                    password: password.text,
                    enabled: existing?.enabled ?? true,
                    host: cleanHost.split('/').first,
                    useHttps: useHttps,
                    port: parsedPort,
                    path: path.text.trim().isEmpty ? '/' : path.text.trim(),
                    userAgent: userAgent.text.trim(),
                  ),
                );
              },
              child: const Text('保存'),
            ),
          ],
        );
      },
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
    this.bottomBar,
  });

  final String title;
  final String description;
  final IconData icon;
  final SourcePalette palette;
  final AsyncValue<List<MediaServer>> servers;
  final MediaServerStore store;
  final void Function(BuildContext, MediaServer) open;

  /// Bottom bar kept under the list (WebDAV audio player, so
  /// music keeps its controls when backing out to the servers).
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SourcePageShell(
      title: title,
      palette: palette,
      body: Column(
        children: [
          Expanded(
            child: servers.when(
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
                          await store.add(draft);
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
                        onTap: server.enabled
                            ? () => open(context, server)
                            : null,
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
          ),
          ?bottomBar,
        ],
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
    bottomBar: const DavAudioPlayerBar(),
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

/// Folder search row: text field + 手机扫码搜索 + optional
/// favorite. On TV the QR button sits right of the text field,
/// where D-pad right is trapped moving the text cursor — the
/// button was unreachable by remote (Jason 1.1.79). Right at
/// end-of-text now moves focus to the QR button, left on the
/// QR button returns to the field. TV only (isTvMode gate);
/// touch/mouse platforms keep plain cursor behaviour. The QR
/// button is an OutlinedButton with the theme's own focused
/// border, so the single strong highlight stays unique.
class DavFolderSearchBar extends ConsumerStatefulWidget {
  const DavFolderSearchBar({
    super.key,
    required this.controller,
    required this.query,
    required this.onChanged,
    required this.onClear,
    required this.onQrKeyword,
    this.trailing,
  });

  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final ValueChanged<String> onQrKeyword;
  final Widget? trailing;

  @override
  ConsumerState<DavFolderSearchBar> createState() => _DavFolderSearchBarState();
}

class _DavFolderSearchBarState extends ConsumerState<DavFolderSearchBar> {
  final _searchFocus = FocusNode(debugLabel: 'webdav folder search');
  final _qrFocus = FocusNode(debugLabel: 'webdav qr search button');

  bool get _isTv =>
      isTvMode(context, ref.read(androidTvProvider).value ?? false);

  @override
  void initState() {
    super.initState();
    _searchFocus.onKeyEvent = (node, event) {
      if (event is! KeyDownEvent || !_isTv) {
        return KeyEventResult.ignored;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
        final selection = widget.controller.selection;
        final atEnd =
            !selection.isValid ||
            selection.baseOffset >= widget.controller.text.length;
        if (atEnd) {
          _qrFocus.requestFocus();
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    };
  }

  @override
  void dispose() {
    _searchFocus.dispose();
    _qrFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(androidTvProvider);
    return Row(
      children: [
        Expanded(
          child: TextField(
            key: const Key('webdav-folder-search'),
            controller: widget.controller,
            focusNode: _searchFocus,
            // Never autofocus: on TV the remote must land
            // on a movable control, confirm opens editing.
            decoration: InputDecoration(
              hintText: '搜索本文件夹',
              prefixIcon: const Icon(LucideIcons.search),
              suffixIcon: widget.query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(LucideIcons.x),
                      tooltip: '清空搜索',
                      onPressed: widget.onClear,
                    ),
            ),
            onChanged: widget.onChanged,
          ),
        ),
        const SizedBox(width: 8),
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.arrowLeft &&
                _isTv) {
              _searchFocus.requestFocus();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: QrInputButton(
            focusNode: _qrFocus,
            title: '扫码搜索本文件夹',
            label: '扫码搜索',
            fields: [
              QrFormField(
                key: 'keyword',
                label: '搜索关键词',
                initialValue: widget.query,
              ),
            ],
            onValues: (values) => widget.onQrKeyword(values['keyword'] ?? ''),
          ),
        ),
        if (widget.trailing != null) ...[
          const SizedBox(width: 4),
          widget.trailing!,
        ],
      ],
    );
  }
}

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
  late Future<List<DavEntry>> _future = _load();

  /// Last loaded listing, for the favorite heart (episode count
  /// and poster) without re-listing the folder.
  List<DavEntry> _entries = const [];

  Future<List<DavEntry>> _load() async {
    final entries = await _client.list(widget.url);
    _entries = entries;
    return entries;
  }

  // Search inside this folder (Jason 1.1.60): folders can hold
  // hundreds of files. The list is one Depth:1 PROPFIND, so
  // filtering the loaded entries searches the whole folder.
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _setQuery(String value) => setState(() => _query = value);

  void _clearSearch() {
    _searchController.clear();
    _setQuery('');
  }

  void _retry() => setState(() => _future = _load());

  /// Relay URL for [entry]; direct URL + auth as fallback.
  Future<({Uri url, Map<String, String> headers})> _relay(
    DavEntry entry,
  ) async {
    try {
      final url = await MediaServerProxy.open(
        Uri.parse(entry.href),
        _client.authHeaders,
        knownLength: entry.size,
      );
      return (url: url, headers: const <String, String>{});
    } catch (_) {
      return (url: Uri.parse(entry.href), headers: _client.authHeaders);
    }
  }

  Future<void> _play(DavEntry entry, List<DavEntry> entries) async {
    // Relay through the local proxy: AList answers with a 302 to
    // the drive CDN, and most drives reject the player carrying
    // WebDAV auth across that redirect. The proxy follows it
    // correctly and forwards Range for seeking.
    if (entry.kind == DavKind.audio) {
      // Music stays on this page (Jason 1.1.50): same-folder
      // tracks form the queue, the bottom audio bar appears
      // under the list — no video player page.
      final tracks = entries.where((e) => e.kind == DavKind.audio).toList();
      final initial = tracks.indexWhere((e) => e.href == entry.href);
      final audio = DavAudioPlayerController.instance;
      if (audio.isCurrentTrack(entry) && audio.hasQueue) {
        await audio.toggle();
        return;
      }
      await FmAudioPlayerController.instance.stop();
      await audio.playQueue(
        tracks,
        initial < 0 ? 0 : initial,
        (track) => _relay(track),
      );
      return;
    }
    // A film must never overlap the music.
    await DavAudioPlayerController.instance.stop();
    if (!mounted) return;
    // Same-folder videos form the episode queue (natural
    // order from the listing), like music tracks and photos:
    // finishing one auto-plays the next (Jason 1.1.61: WebDAV
    // 视频播完不会自动下一集 — the queue was never passed).
    final videos = entries.where((e) => e.kind == DavKind.video).toList();
    final initial = videos.indexWhere((e) => e.href == entry.href);
    Future<({Uri url, Map<String, String> headers})> resolveVideo(
      int index,
    ) async {
      final relayed = await _relay(videos[index]);
      // 139 returns a transcoded HLS master playlist for some
      // files (1.1.53): rename the relay URL to .m3u8 so the
      // player picks its HLS pipeline. The relay routes by
      // token, so the name is free to change.
      final url = MediaServerProxy.isHls(relayed.url)
          ? relayed.url.replace(
              pathSegments: [
                ...relayed.url.pathSegments.take(1),
                'playlist.m3u8',
              ],
            )
          : relayed.url;
      return (url: url, headers: relayed.headers);
    }

    final first = await resolveVideo(initial < 0 ? 0 : initial);
    final relay = (url: first.url, headers: first.headers);
    // Surface an upstream refusal (139-style) as a readable
    // message instead of only a player timeout.
    final diagnostic = await MediaServerProxy.probe(relay.url);
    if (!mounted) return;
    final playUrl = relay.url;
    if (diagnostic != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(diagnostic)));
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayPage(
          videoUrl: playUrl.toString(),
          title: widget.title ?? widget.server.name,
          isLive: false,
          httpHeaders: relay.headers,
          episodeTitles: videos.map((e) => e.name).toList(),
          initialEpisode: initial < 0 ? 0 : initial,
          resolveEpisode: resolveVideo,
          playlistLabel: '播放列表',
        ),
      ),
    );
  }

  void _open(DavEntry entry, List<DavEntry> entries) {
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
        _play(entry, entries);
      case DavKind.image:
        // Same-folder photos browse continuously: swipe, arrow
        // keys / TV remote, mouse wheel, on-screen buttons.
        final images = entries.where((e) => e.kind == DavKind.image).toList();
        final initial = images.indexWhere((e) => e.href == entry.href);
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => DavPhotoViewerPage(
              images: images,
              initialIndex: initial < 0 ? 0 : initial,
              headers: _client.authHeaders,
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
    // Back clears an active search first, then leaves the folder.
    return PopScope(
      canPop: _query.trim().isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _clearSearch();
      },
      child: SourcePageShell(
        title: widget.title ?? widget.server.name,
        palette: SourcePalette.webdav,
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: DavFolderSearchBar(
                controller: _searchController,
                query: _query,
                onChanged: _setQuery,
                onClear: _clearSearch,
                onQrKeyword: (keyword) {
                  _searchController.text = keyword;
                  _setQuery(keyword);
                },
                // Favorite this series folder (Jason 1.1.63):
                // home tap plays all its videos as a queue.
                // The server root is not a series folder.
                trailing: widget.url == null
                    ? null
                    : FavoriteButton(
                        favorite: webDavFolderFavorite(
                          widget.server,
                          widget.url!,
                          widget.title ?? widget.server.name,
                          entries: _entries,
                        ),
                      ),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<DavEntry>>(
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
                  final visible = filterDavEntries(entries, _query);
                  if (visible.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('没有找到包含“${_query.trim()}”的文件'),
                          const SizedBox(height: 12),
                          OutlinedButton(
                            onPressed: _clearSearch,
                            child: const Text('清空搜索'),
                          ),
                        ],
                      ),
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                        child: Text(
                          _query.trim().isEmpty
                              ? '共 ${entries.length} 项'
                              : '找到 ${visible.length} 项（共 ${entries.length} 项）',
                        ),
                      ),
                      Expanded(
                        child: ListView.builder(
                          padding: const EdgeInsets.all(16),
                          itemCount: visible.length,
                          itemBuilder: (context, index) {
                            final entry = visible[index];
                            return ListenableBuilder(
                              listenable: DavAudioPlayerController.instance,
                              builder: (context, _) {
                                final audio = DavAudioPlayerController.instance;
                                final current = audio.isCurrentTrack(entry);
                                return Card(
                                  child: ListTile(
                                    leading: Icon(
                                      current && audio.isPlaying
                                          ? LucideIcons.pause
                                          : _icon(entry),
                                    ),
                                    title: Text(
                                      entry.name,
                                      style: TextStyle(
                                        fontWeight: current
                                            ? FontWeight.w700
                                            : FontWeight.normal,
                                      ),
                                    ),
                                    subtitle: !current && entry.size == null
                                        ? null
                                        : Text(
                                            [
                                              if (current)
                                                audio.isPlaying
                                                    ? '正在播放'
                                                    : '已暂停',
                                              if (entry.size != null)
                                                _formatSize(entry.size!),
                                            ].join(' · '),
                                          ),
                                    trailing: entry.isDirectory
                                        ? Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              // Favorite the folder
                                              // without entering it.
                                              FavoriteButton(
                                                favorite: webDavFolderFavorite(
                                                  widget.server,
                                                  entry.href,
                                                  entry.name,
                                                ),
                                                iconSize: 20,
                                              ),
                                              const Icon(
                                                LucideIcons.chevronRight,
                                              ),
                                            ],
                                          )
                                        : current
                                        ? const Icon(
                                            LucideIcons.check,
                                            size: 18,
                                          )
                                        : null,
                                    onTap: () => _open(entry, entries),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            const DavAudioPlayerBar(),
          ],
        ),
      ),
    );
  }
}

/// Full-screen photo viewer over one folder's images: previous /
/// next without leaving the page (Jason 1.1.49). Touch swipe,
/// Windows arrow keys + mouse wheel + buttons, TV remote arrows.
class DavPhotoViewerPage extends StatefulWidget {
  const DavPhotoViewerPage({
    super.key,
    required this.images,
    required this.initialIndex,
    required this.headers,
  });
  final List<DavEntry> images;
  final int initialIndex;
  final Map<String, String> headers;
  @override
  State<DavPhotoViewerPage> createState() => _DavPhotoViewerPageState();
}

class _DavPhotoViewerPageState extends State<DavPhotoViewerPage> {
  late final _controller = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _precache(_index));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _precache(int index) {
    for (final i in [index - 1, index + 1]) {
      if (i >= 0 && i < widget.images.length && mounted) {
        precacheImage(
          NetworkImage(widget.images[i].href, headers: widget.headers),
          context,
        ).catchError((Object _) {});
      }
    }
  }

  void _go(int delta) {
    final next = (_index + delta).clamp(0, widget.images.length - 1);
    if (next == _index) return;
    _controller.animateToPage(
      next,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _go(1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _go(-1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.images[_index];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(entry.name, overflow: TextOverflow.ellipsis),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Text(
                '${_index + 1} / ${widget.images.length}',
                style: const TextStyle(color: Colors.white),
              ),
            ),
          ),
        ],
      ),
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: Listener(
          onPointerSignal: (signal) {
            if (signal is PointerScrollEvent) {
              if (signal.scrollDelta.dy > 0) _go(1);
              if (signal.scrollDelta.dy < 0) _go(-1);
            }
          },
          child: Stack(
            children: [
              PageView.builder(
                controller: _controller,
                itemCount: widget.images.length,
                onPageChanged: (index) {
                  setState(() => _index = index);
                  _precache(index);
                },
                itemBuilder: (_, index) => InteractiveViewer(
                  child: Center(
                    child: Image.network(
                      widget.images[index].href,
                      headers: widget.headers,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Text(
                        '图片加载失败，请检查网络后重试',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
              if (_index > 0)
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    icon: const Icon(
                      LucideIcons.chevronLeft,
                      color: Colors.white,
                      size: 36,
                    ),
                    tooltip: '上一张',
                    onPressed: () => _go(-1),
                  ),
                ),
              if (_index + 1 < widget.images.length)
                Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    icon: const Icon(
                      LucideIcons.chevronRight,
                      color: Colors.white,
                      size: 36,
                    ),
                    tooltip: '下一张',
                    onPressed: () => _go(1),
                  ),
                ),
            ],
          ),
        ),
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

  Future<void> _open(EmbyItem item, [List<EmbyItem> items = const []]) async {
    if (item.isPlayable) {
      try {
        final url = await _client.playbackUrl(item);
        if (!mounted) return;
        // Same-season episodes form the queue so finishing one
        // auto-plays the next; movies/search results stay
        // single (unrelated titles must not chain).
        final episodes = widget.item?.type == 'Season'
            ? (items.where((e) => e.type == 'Episode').toList()..sort((a, b) {
                final bySeason = (a.parentIndexNumber ?? 0).compareTo(
                  b.parentIndexNumber ?? 0,
                );
                return bySeason != 0
                    ? bySeason
                    : (a.indexNumber ?? 0).compareTo(b.indexNumber ?? 0);
              }))
            : const <EmbyItem>[];
        final initial = episodes.indexWhere((e) => e.id == item.id);
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PlayPage(
              videoUrl: url,
              title: episodes.length > 1
                  ? (widget.item?.name ?? item.name)
                  : item.name,
              isLive: false,
              httpHeaders: _client.playbackHeaders,
              episodeTitles: episodes.map((e) => e.name).toList(),
              initialEpisode: initial < 0 ? 0 : initial,
              resolveEpisode: episodes.length > 1
                  ? (index) async => (
                      url: Uri.parse(
                        await _client.playbackUrl(episodes[index]),
                      ),
                      headers: _client.playbackHeaders,
                    )
                  : null,
              playlistLabel: '播放列表',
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
    final item = widget.item;
    return SourcePageShell(
      title: item?.name ?? widget.server.name,
      palette: SourcePalette.emby,
      actions: [
        // Favorite the series/season being browsed (1.1.63).
        if (item != null && const {'Series', 'Season'}.contains(item.type))
          FavoriteButton(favorite: embyItemFavorite(widget.server, item)),
      ],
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
                      onTap: () => _open(item, items),
                      borderRadius: BorderRadius.circular(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: Stack(
                              children: [
                                Positioned.fill(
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
                                // Favorite without opening (movies
                                // play on tap, so the heart is
                                // their only entry; 1.1.63).
                                if (const {
                                  'Movie',
                                  'Series',
                                  'Season',
                                  'Episode',
                                  'Video',
                                }.contains(item.type))
                                  Positioned(
                                    top: 2,
                                    right: 2,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(
                                          alpha: 0.35,
                                        ),
                                        shape: BoxShape.circle,
                                      ),
                                      child: FavoriteButton(
                                        favorite: embyItemFavorite(
                                          widget.server,
                                          item,
                                        ),
                                        iconSize: 18,
                                      ),
                                    ),
                                  ),
                              ],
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
