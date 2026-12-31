import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../services/bili_music_service.dart';
import '../widgets/bili_audio_player.dart';

/// Bili音乐 (Jason 1.1.73, phase 1): QR login, my favorite
/// folders -> tracks, bottom-bar playback. Entry points: sidebar
/// under 收藏 on Windows/tablet/iPad, bili logo beside FM on
/// phones; TV has no entry for now. Signed-out users can browse a
/// public folder by ID and are guided to scan-login for their own.
class BiliMusicPage extends StatefulWidget {
  const BiliMusicPage({super.key});

  @override
  State<BiliMusicPage> createState() => _BiliMusicPageState();
}

class _BiliMusicPageState extends State<BiliMusicPage> {
  final _service = BiliMusicService.instance;
  final _publicIdController = TextEditingController();

  bool _loading = true;
  String? _error;
  List<BiliFolder> _folders = const [];
  BiliFolder? _currentFolder;
  List<BiliTrack> _tracks = const [];
  int _page = 0;
  bool _hasMore = false;
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _publicIdController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _service.loadSession();
      if (_service.isLoggedIn) {
        try {
          await _service.refreshProfile();
        } on BiliException catch (e) {
          if (e.code == -101) {
            // Expired login: fall back to the signed-out guide.
            if (mounted) {
              setState(() {
                _folders = const [];
                _error = e.message;
              });
            }
          } else {
            rethrow;
          }
        }
      }
      if (_service.isLoggedIn) {
        final folders = await _service.fetchMyFolders();
        if (!mounted) return;
        setState(() => _folders = folders);
        if (folders.isNotEmpty && _currentFolder == null) {
          await _openFolder(folders.first);
        }
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is BiliException
              ? error.message
              : '加载失败，请检查网络后重试。',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openFolder(BiliFolder folder) async {
    setState(() {
      _currentFolder = folder;
      _tracks = const [];
      _page = 0;
      _hasMore = false;
      _error = null;
      _loading = true;
    });
    try {
      final result = await _service.fetchFolderPage(folder.id, page: 1);
      if (!mounted) return;
      setState(() {
        _currentFolder = result.folder;
        _tracks = result.tracks;
        _page = 1;
        _hasMore = result.hasMore;
      });
    } catch (error) {
      if (mounted) {
        setState(
          () =>
              _error = error is BiliException ? error.message : '打开收藏夹失败，请重试。',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    final folder = _currentFolder;
    if (folder == null || !_hasMore || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final result = await _service.fetchFolderPage(folder.id, page: _page + 1);
      if (!mounted) return;
      setState(() {
        _tracks = [..._tracks, ...result.tracks];
        _page = result.page;
        _hasMore = result.hasMore;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is BiliException ? error.message : '加载更多失败，请重试。',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _login() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => const _BiliQrLoginDialog(),
    );
    if (ok == true && mounted) {
      setState(() {
        _currentFolder = null;
        _tracks = const [];
      });
      await _load();
    }
  }

  Future<void> _logout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('退出 B站登录？'),
        content: const Text('退出后我的收藏夹不可用，公开收藏夹仍可浏览。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('退出登录'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await _service.logout();
    if (!mounted) return;
    setState(() {
      _folders = const [];
      _currentFolder = null;
      _tracks = const [];
      _error = null;
    });
  }

  void _browsePublic() {
    final id = _publicIdController.text.trim();
    if (id.isEmpty) return;
    _openFolder(BiliFolder(id: id, title: '公开收藏夹 $id'));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = _service.session;
    final wide = MediaQuery.sizeOf(context).width > 800;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bili音乐'),
        actions: [
          IconButton(
            icon: const Icon(LucideIcons.refreshCw),
            tooltip: '刷新',
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: Column(
        children: [
          _userBar(theme, session),
          if (_error != null)
            MaterialBanner(
              content: Text(_error!),
              actions: [TextButton(onPressed: _load, child: const Text('重试'))],
            ),
          Expanded(child: _body(theme, wide)),
        ],
      ),
    );
  }

  Widget _userBar(ThemeData theme, BiliSession session) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: theme.colorScheme.primaryContainer,
            backgroundImage: session.face != null && session.face!.isNotEmpty
                ? NetworkImage(
                    session.face!,
                    headers: const {'Referer': biliReferer},
                  )
                : null,
            child: session.face == null || session.face!.isEmpty
                ? const Icon(LucideIcons.music, size: 20)
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.isLoggedIn ? (session.uname ?? 'B站用户') : '未登录',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  session.isLoggedIn
                      ? '登录凭据 ${session.maskedSessData} · 只存本机'
                      : '扫码登录后可看我的收藏夹',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (session.isLoggedIn)
            OutlinedButton(onPressed: _logout, child: const Text('退出登录'))
          else
            FilledButton.icon(
              onPressed: _login,
              icon: const Icon(LucideIcons.qrCode, size: 18),
              label: const Text('扫码登录'),
            ),
        ],
      ),
    );
  }

  Widget _body(ThemeData theme, bool wide) {
    if (_loading && _tracks.isEmpty && _folders.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!_service.isLoggedIn && _currentFolder == null) {
      return _signedOutGuide(theme);
    }
    final folderList = _folderList(theme);
    final trackList = _trackList(theme);
    if (wide && _folders.isNotEmpty) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 300, child: folderList),
          const VerticalDivider(width: 1),
          Expanded(child: trackList),
        ],
      );
    }
    return Column(
      children: [
        if (_folders.isNotEmpty) SizedBox(height: 120, child: folderList),
        Expanded(child: trackList),
      ],
    );
  }

  Widget _signedOutGuide(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Icon(LucideIcons.music, size: 56, color: theme.colorScheme.primary),
        const SizedBox(height: 16),
        const Text(
          '扫码登录 B站，听你的收藏夹',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          '登录后显示我的收藏夹，点歌进底部播放条，后台继续播放。'
          '未登录也可以输入公开收藏夹 ID 先浏览。',
          style: theme.textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        Center(
          child: FilledButton.icon(
            onPressed: _login,
            icon: const Icon(LucideIcons.qrCode),
            label: const Text('扫码登录'),
          ),
        ),
        const SizedBox(height: 32),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _publicIdController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '公开收藏夹 ID',
                  hintText: '例如 123456789',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _browsePublic(),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(onPressed: _browsePublic, child: const Text('浏览')),
          ],
        ),
      ],
    );
  }

  Widget _folderList(ThemeData theme) {
    final wide = MediaQuery.sizeOf(context).width > 800;
    return ListView.builder(
      scrollDirection: wide ? Axis.vertical : Axis.horizontal,
      padding: const EdgeInsets.all(12),
      itemCount: _folders.length,
      itemBuilder: (context, index) {
        final folder = _folders[index];
        final selected = folder.id == _currentFolder?.id;
        final tile = ListTile(
          selected: selected,
          leading: BiliCover(url: folder.cover, size: 44),
          title: Text(
            folder.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text('${folder.mediaCount} 首'),
          onTap: () => _openFolder(folder),
        );
        return wide
            ? Card(child: tile)
            : SizedBox(width: 240, child: Card(child: tile));
      },
    );
  }

  Widget _trackList(ThemeData theme) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_currentFolder == null) {
      return const Center(child: Text('选择一个收藏夹'));
    }
    if (_tracks.isEmpty) {
      return Center(
        child: Text(_error ?? '这个收藏夹里没有可播放的视频', textAlign: TextAlign.center),
      );
    }
    final player = BiliAudioPlayerController.instance;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) => ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
        itemCount: _tracks.length + (_hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index >= _tracks.length) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: _loadingMore
                    ? const CircularProgressIndicator()
                    : OutlinedButton(
                        onPressed: _loadMore,
                        child: const Text('加载更多'),
                      ),
              ),
            );
          }
          final track = _tracks[index];
          final current = player.isCurrent(track);
          return Card(
            child: ListTile(
              leading: BiliCover(url: track.cover, size: 48),
              title: Text(
                track.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: current ? FontWeight.w800 : FontWeight.w600,
                  color: current ? theme.colorScheme.primary : null,
                ),
              ),
              subtitle: Text(
                [
                  track.author,
                  track.durationText,
                ].where((s) => s.isNotEmpty).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Icon(
                current && player.isPlaying
                    ? LucideIcons.pause
                    : LucideIcons.play,
              ),
              onTap: () {
                if (current) {
                  unawaited(player.toggle());
                } else {
                  unawaited(player.playQueue(_tracks, index));
                }
              },
            ),
          );
        },
      ),
    );
  }
}

class _BiliQrLoginDialog extends StatefulWidget {
  const _BiliQrLoginDialog();

  @override
  State<_BiliQrLoginDialog> createState() => _BiliQrLoginDialogState();
}

class _BiliQrLoginDialogState extends State<_BiliQrLoginDialog> {
  final _service = BiliMusicService.instance;
  Timer? _timer;
  String? _qrUrl;
  String? _key;
  String _status = '正在生成二维码…';
  bool _expired = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _generate();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _generate() async {
    _timer?.cancel();
    setState(() {
      _qrUrl = null;
      _expired = false;
      _status = '正在生成二维码…';
    });
    try {
      final qr = await _service.generateQrCode();
      if (!mounted) return;
      setState(() {
        _qrUrl = qr.url;
        _key = qr.key;
        _status = '用哔哩哔哩 App 扫码登录';
      });
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    } catch (error) {
      if (mounted) {
        setState(
          () =>
              _status = error is BiliException ? error.message : '生成二维码失败，请重试。',
        );
      }
    }
  }

  Future<void> _poll() async {
    final key = _key;
    if (key == null || _done) return;
    try {
      final result = await _service.pollQrCode(key);
      if (!mounted || _done) return;
      switch (result.state) {
        case BiliQrState.waitingScan:
          setState(() => _status = '用哔哩哔哩 App 扫码登录');
        case BiliQrState.scanned:
          setState(() => _status = '已扫码，请在手机上确认登录');
        case BiliQrState.expired:
          _timer?.cancel();
          setState(() {
            _expired = true;
            _status = '二维码已过期，请刷新';
          });
        case BiliQrState.success:
          _done = true;
          _timer?.cancel();
          Navigator.pop(context, true);
        case BiliQrState.unknown:
          setState(
            () => _status = result.message.isEmpty ? '等待扫码…' : result.message,
          );
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _status = error is BiliException
              ? error.message
              : '轮询登录状态失败，请重试。',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('扫码登录 B站'),
      content: SizedBox(
        width: 280,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 220,
              height: 220,
              child: _qrUrl == null
                  ? const Center(child: CircularProgressIndicator())
                  : QrImageView(
                      data: _qrUrl!,
                      size: 220,
                      backgroundColor: Colors.white,
                    ),
            ),
            const SizedBox(height: 16),
            Text(_status, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            const Text(
              '登录凭据只保存在本机，不会上传。',
              style: TextStyle(fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
      actions: [
        if (_expired || _qrUrl == null)
          TextButton(onPressed: _generate, child: const Text('刷新二维码')),
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
      ],
    );
  }
}
