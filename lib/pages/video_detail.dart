import 'dart:ui';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../models/movie.dart';
import '../models/site.dart';
import '../services/cms_service.dart';
import '../services/video_result_grouping.dart';
import '../services/douban_service.dart';
import '../services/config_service.dart';
import '../providers/history_provider.dart';
import '../services/video_quality_service.dart';
import '../services/source_optimizer_service.dart';
import '../services/tvbox_service.dart';
import '../services/hiker_service.dart';
import '../services/web_source_discovery.dart';
import '../services/web_source_service.dart';
import 'tvbox.dart' show openTvBoxPlaybackPage;
import '../widgets/cover_image.dart';
import '../widgets/zen_ui.dart';
import '../widgets/video_player.dart';
import '../widgets/playback_line_picker.dart';

class VideoDetailPage extends ConsumerStatefulWidget {
  final DoubanSubject subject;
  final List<VideoDetail> searchResults;
  final VideoDetail? preferredSource;

  const VideoDetailPage({
    super.key,
    required this.subject,
    this.searchResults = const [],
    this.preferredSource,
  });

  @override
  ConsumerState<VideoDetailPage> createState() => _VideoDetailPageState();
}

class _VideoDetailPageState extends ConsumerState<VideoDetailPage> with WidgetsBindingObserver, TickerProviderStateMixin {
  late TabController _tabController;
  late HistoryNotifier _historyNotifier;
  
  DoubanSubject? _fullSubject;
  bool _isDetailLoading = true;
  String _doubanId = '';
  
  // 核心数据
  final List<VideoDetail> _availableSources = [];
  final Map<String, TvBoxSource> _tvBoxSources = {};
  final _webSources = <String, WebSource>{};
  final _hikerSources = <String, HikerSource>{};
  final _hikerDetails = <VideoDetail, HikerDetail>{};
  VideoDetail? _currentSource;
  VideoDetail? _pendingSource;
  int _lineIndex = 0;
  int _sourceRequest = 0;
  Future<TvBoxPlayback>? _tvBoxPlayback;
  PlayGroup? get _selectedLine => _currentSource?.playGroups[_lineIndex];
  int _currentEpisodeIndex = 0;
  double? _initialResumePosition;
  bool _autoPlayNext = true;
  SkipConfig _skipConfig = SkipConfig();

  // 状态跟踪
  String _loadingMessage = '正在搜索播放源...';
  bool _isSearching = true;
  bool _noSitesConfigured = false;
  bool _isOptimizing = false;
  bool _hasTriggeredInitialInit = false;
  bool _descending = false;
  bool _isEpisodeSelectorCollapsed = false;

  final _scoreMap = <VideoDetail, double>{};
  final _qualityInfoMap = <VideoDetail, VideoQualityInfo>{};
  final _testedLines = <VideoDetail, int>{};
  final _probeQueue = <VideoDetail>[];
  final _probes = <VideoDetail>{};
  final _tvBoxDetails = <VideoDetail, Future<VideoDetail>>{};
  
  final GlobalKey<EchoVideoPlayerState> _playerKey = GlobalKey<EchoVideoPlayerState>();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    WidgetsBinding.instance.addObserver(this);
    _doubanId = widget.subject.id;
    _checkHistoryAndLoadData();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _historyNotifier = ref.read(historyProvider.notifier);
  }

  void _checkHistoryAndLoadData() async {
    // 1. 尝试从历史记录中恢复状态
    final history = ref.read(historyProvider).value ?? [];
    final record = history.firstWhere(
      (r) => r.searchTitle == widget.subject.title,
      orElse: () => PlayRecord(
        title: '', 
        sourceName: '', 
        cover: '', 
        year: '', 
        index: 0, 
        totalEpisodes: 0, 
        playTime: 0, 
        totalTime: 0, 
        saveTime: 0, 
        searchTitle: ''
      ),
    );

    if (record.title.isNotEmpty) {
      debugPrint('找到历史记录：第 ${record.index} 集，进度 ${record.playTime}s');
      setState(() {
        _currentEpisodeIndex = record.index;
        _initialResumePosition = record.playTime.toDouble();
        if (_doubanId.isEmpty && record.doubanId != null && record.doubanId!.isNotEmpty) {
          _doubanId = record.doubanId!;
        }
      });
    }

    // 2. 正常加载数据
    unawaited(_loadData());
  }

  Future<void> _loadData() async {
    final cmsService = ref.read(cmsServiceProvider);
    final configService = ref.read(configServiceProvider);
    final tvBox = ref.read(tvBoxServiceProvider);
    final web = ref.read(webSourceServiceProvider);
    final hiker = ref.read(hikerServiceProvider);
    unawaited(_loadMetadata());

    final cmsSites = configService.getSites().catchError((Object _) => <SiteConfig>[]);
    final stations = tvBox.sources().catchError((Object _) => <TvBoxSource>[]);
    final websites = web.sources().catchError((Object _) => <WebSource>[]);
    final programs = hiker.sources().catchError((Object _) => <HikerSource>[]);
    final sites = (await cmsSites).where((site) => !site.disabled);
    final tvBoxSources = (await stations).where((source) => source.enabled);
    final webSources = (await websites).where((source) => source.enabled);
    final hikerSources = (await programs).where((source) => source.enabled);
    if (!mounted) return;
    _tvBoxSources.addEntries(tvBoxSources.map((source) => MapEntry(source.id, source)));
    _webSources.addEntries(webSources.map((source) => MapEntry(source.id, source)));
    _hikerSources.addEntries(hikerSources.map((source) => MapEntry(source.id, source)));

    final initial = widget.searchResults.where(
      (video) => (!video.isTvBox || _tvBoxSources.containsKey(video.source)) &&
          (!video.isWebSource || _webSources.containsKey(video.source)) &&
          (!video.isHiker || _hikerSources.containsKey(video.source)),
    ).toList();
    _addSources(initial);
    final preferred = widget.preferredSource;
    if (preferred != null) {
      if (initial.contains(preferred)) {
        unawaited(_switchSource(preferred));
      } else {
        _showSourceError(const FormatException('此站源已停用或删除'));
      }
    }

    final searched = initial.map((video) => video.source).toSet();
    final pendingSites = sites.where((site) => !searched.contains(site.key)).toList();
    final pendingTvBox = tvBoxSources.where((source) => !searched.contains(source.id));
    final title = _normalizeTitle(widget.subject.title);
    await for (final results in cmsService.searchAllStream(
      pendingSites,
      widget.subject.title,
      extraSources: [
        for (final source in pendingTvBox)
          () => tvBox.search(source, widget.subject.title),
      ],
      miniProgramSources: [
        for (final source in hikerSources.where((source) => !searched.contains(source.id)))
          () => hiker.search(source, widget.subject.title),
      ],
      webSources: [
        for (final source in webSources.where((source) => !searched.contains(source.id)))
          () => web.search(source, widget.subject.title),
      ],
    )) {
      if (!mounted) return;
      final added = _addSources(results.where((video) {
        final candidate = _normalizeTitle(video.title);
        final year = widget.subject.year;
        return candidate.isNotEmpty &&
            (candidate.contains(title) || title.contains(candidate)) &&
            (year == null || year.isEmpty || video.year == null ||
              video.year!.isEmpty || video.year == year);
      }));
      if (added.isNotEmpty && !_hasTriggeredInitialInit) unawaited(_startDynamicInitialization());
    }
    if (!mounted) return;
    setState(() {
      _isSearching = false;
      _noSitesConfigured = sites.isEmpty && _tvBoxSources.isEmpty && _webSources.isEmpty && _hikerSources.isEmpty && initial.isEmpty;
      if (_availableSources.isEmpty) {
        _loadingMessage = _noSitesConfigured ? '未配置有效视频源' : '未搜到可用资源';
      }
    });
  }

  static String _normalizeTitle(String title) =>
      title.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  Future<void> _addNewStations(List<TvBoxSource> stations) async {
    final additions = stations.where((station) =>
        station.enabled && !_tvBoxSources.containsKey(station.id)).toList();
    if (additions.isEmpty) return;
    final service = ref.read(tvBoxServiceProvider);
    final title = _normalizeTitle(widget.subject.title);
    for (final station in additions) {
      _tvBoxSources[station.id] = station;
    }
    await Future.wait(additions.map((station) async {
      try {
        final videos = await service.search(station, widget.subject.title);
        if (!mounted) return;
        final added = _addSources(videos.where((video) {
          final candidate = _normalizeTitle(video.title);
          final year = widget.subject.year;
          return candidate.isNotEmpty &&
              (candidate.contains(title) || title.contains(candidate)) &&
              (year == null || year.isEmpty || video.year == null || video.year!.isEmpty || video.year == year);
        }));
        if (added.isNotEmpty && !_hasTriggeredInitialInit) unawaited(_startDynamicInitialization());
      } catch (_) {
        if (mounted && identical(_tvBoxSources[station.id], station)) {
          _tvBoxSources.remove(station.id);
        }
      }
    }));
  }

  Future<void> _loadMetadata() async {
    final service = ref.read(doubanServiceProvider);
    try {
      if (_doubanId.isEmpty) {
        final results = await service.search(widget.subject.title);
        if (!mounted) return;
        final normalized = _normalizeTitle(widget.subject.title);
        _doubanId = results.where((item) => _normalizeTitle(item.title) == normalized)
            .firstOrNull?.id ?? '';
      }
      if (_doubanId.isNotEmpty) {
        final metadata = await service.getDetail(_doubanId);
        if (mounted) setState(() => _fullSubject = metadata);
      }
    } catch (error) {
      debugPrint('豆瓣资料读取失败: $error');
    } finally {
      if (mounted) setState(() => _isDetailLoading = false);
    }
  }

  List<VideoDetail> _addSources(Iterable<VideoDetail> sources) {
    final seen = _availableSources.toSet();
    final added = sources.where(seen.add).toList();
    if (added.isEmpty) return added;
    setState(() => _availableSources.addAll(added));
    if (!_hasTriggeredInitialInit) {
      _hasTriggeredInitialInit = true;
      unawaited(_startDynamicInitialization());
    }
    return added;
  }

  Future<void> _startDynamicInitialization() async {
    // Playback starts as soon as the first search batch arrives. Background
    // downloads must not compete with playback or delay the source list.
    await Future<void>.delayed(Duration.zero);
    if (!mounted || _sourceRequest != 0 || _currentSource != null) return;
    final ranked = List<VideoDetail>.of(_availableSources)
      ..sort((a, b) => (_scoreMap[b] ?? -1).compareTo(_scoreMap[a] ?? -1));
    final prepared = [
      for (final video in ranked)
        if (video.playGroups.isNotEmpty && _qualityInfoMap[video]?.hasError != true)
          video,
    ];
    final candidates = {...prepared, ...ranked};
    for (final source in candidates) {
      if (!mounted || _sourceRequest != 0 || _currentSource != null) return;
      if (await _switchSource(source, automatic: true)) return;
    }
    if (mounted && _sourceRequest == 0) {
      setState(() => _loadingMessage = '没有可用线路，请在源站中重试');
    }
  }

  void _queueProbes(Iterable<VideoDetail> sources, {bool refresh = false}) {
    for (final source in sources) {
      if (_probes.contains(source) || _probeQueue.contains(source) ||
          !refresh && _qualityInfoMap.containsKey(source)) {
        continue;
      }
      if (refresh) {
        _qualityInfoMap.remove(source);
        _scoreMap.remove(source);
      }
      _probeQueue.add(source);
    }
    while (_probes.length < 12 && _probeQueue.isNotEmpty) {
      final hasTvBoxProbe = _probes.any((source) => source.isTvBox);
      final index = _probeQueue.indexWhere((source) => source.isTvBox != hasTvBoxProbe);
      final source = _probeQueue.removeAt(index < 0 ? 0 : index);
      _probes.add(source);
      unawaited(_runProbe(source));
    }
    setState(() => _isOptimizing = _probes.isNotEmpty);
  }

  Future<void> _runProbe(VideoDetail source) async {
    var quality = VideoQualityInfo.error();
    var skipped = false;
    try {
      final detail = await _getSourceDetail(source);
      if (!mounted) return;
      final service = ref.read(videoQualityServiceProvider);
      for (var lineIndex = 0; lineIndex < detail.playGroups.length; lineIndex++) {
        final group = detail.playGroups[lineIndex];
        if (group.urls.isEmpty) continue;
        if (_isTvBoxPlayingOrSelected(source)) {
          skipped = true;
          return;
        }
        final episode = _currentEpisodeIndex >= 0 && _currentEpisodeIndex < group.urls.length
            ? _currentEpisodeIndex : 0;
        try {
          final playback = _needsPlaybackResolution(source)
              ? await _resolveSource(detail, group, episode)
              : (url: Uri.parse(group.urls[episode]), headers: const <String, String>{});
          if (!mounted) return;
          if (_isTvBoxPlayingOrSelected(source)) {
            skipped = true;
            return;
          }
          quality = await service.detectQuality(playback.url.toString(), headers: playback.headers, measureSpeed: false);
          if (!quality.hasError) {
            _testedLines[source] = lineIndex;
            break;
          }
        } catch (_) {
          if (!mounted) return;
        }
      }
    } catch (_) {
      // A failed probe stays visible in the source list and can be retried.
    } finally {
      if (mounted) {
        _probes.remove(source);
        if (!skipped) _qualityInfoMap[source] = quality;
        final scores = ref.read(sourceOptimizerServiceProvider).scores(_qualityInfoMap);
        _scoreMap
          ..clear()
          ..addAll(scores);
        _queueProbes(const []);
      }
    }
  }

  bool _isTvBoxPlayingOrSelected(VideoDetail video) =>
      video.needsSourceDetail && (video.source == _currentSource?.source ||
          video.source == _pendingSource?.source);

  bool _needsPlaybackResolution(VideoDetail video) => video.needsSourceDetail;

  Future<VideoDetail> _getSourceDetail(VideoDetail video) {
    if (video.isHiker) {
      final source = _hikerSources[video.source];
      if (source == null) throw const FormatException('此海阔源已停用或删除');
      return _tvBoxDetails.putIfAbsent(video, () async {
        try {
          final detail = await ref.read(hikerServiceProvider).detail(source, video);
          if (detail.lines.isEmpty) throw const FormatException('此小程序没有返回可播放选集');
          _hikerDetails[video] = detail;
          return VideoDetail(id: video.id, title: video.title, poster: video.poster,
            source: video.source, sourceName: video.sourceName, year: video.year,
            desc: detail.description, playGroups: detail.lines, isHiker: true);
        } catch (_) {
          _tvBoxDetails.remove(video);
          rethrow;
        }
      });
    }
    if (video.isTvBox) return _getTvBoxDetail(video);
    if (!video.isWebSource || video.playGroups.isNotEmpty) return Future.value(video);
    final source = _webSources[video.source];
    if (source == null) throw const FormatException('此网页源已停用或删除');
    return _tvBoxDetails.putIfAbsent(video, () async {
      try {
        return await ref.read(webSourceServiceProvider).detail(source, video);
      } catch (_) {
        _tvBoxDetails.remove(video);
        rethrow;
      }
    });
  }

  Future<VideoDetail> _getTvBoxDetail(VideoDetail video) async {
    final station = _tvBoxSources[video.source];
    if (station == null) throw const FormatException('此 TVBox 站源已停用或删除');
    final pending = _tvBoxDetails.putIfAbsent(
      video, () => ref.read(tvBoxServiceProvider).detail(station, video),
    );
    try {
      final detail = await pending;
      if (detail.playGroups.isEmpty) {
        throw const FormatException('此站源没有可用的播放线路');
      }
      final index = _availableSources.indexOf(video);
      if (mounted && index >= 0 && !identical(_availableSources[index], detail)) {
        setState(() => _availableSources[index] = detail);
      }
      return detail;
    } catch (_) {
      if (identical(_tvBoxDetails[video], pending)) _tvBoxDetails.remove(video);
      if (video.playGroups.isNotEmpty) return video;
      rethrow;
    }
  }

  Future<TvBoxPlayback> _resolveSource(VideoDetail video, PlayGroup group, int episode) async {
    if (video.isHiker) {
      final source = _hikerSources[video.source];
      if (source == null) throw const FormatException('此海阔源已停用或删除');
      final target = group.urls[episode];
      return ref.read(hikerServiceProvider).playback(source, target,
        headers: _hikerDetails[video]?.headers[target] ?? const {});
    }
    if (video.isWebSource) {
      final source = _webSources[video.source];
      if (source == null) throw const FormatException('此网页源已停用或删除');
      return ref.read(webSourceServiceProvider).playback(source, group.urls[episode]);
    }
    final station = _tvBoxSources[video.source];
    if (station == null) throw const FormatException('此 TVBox 站源已停用或删除');
    return ref.read(tvBoxServiceProvider).resolve(
      station, group.name, group.urls[episode],
    );
  }

  void _handlePlayAction(int index, {double? resumePosition}) {
    final group = _selectedLine;
    if (group == null || group.urls.isEmpty) return;
    setState(() {
      if (index != _currentEpisodeIndex || resumePosition != null) _initialResumePosition = resumePosition;
      _currentEpisodeIndex = index >= 0 && index < group.urls.length ? index : 0;
      _prepareTvBoxPlayback();
    });
  }

  void _boundEpisodeIndex(VideoDetail source) {
    if (_currentEpisodeIndex < 0 || _currentEpisodeIndex >= source.playGroups[_lineIndex].urls.length) {
      _currentEpisodeIndex = 0;
      _initialResumePosition = null;
    }
  }

  Future<bool> _switchSource(VideoDetail source, {bool automatic = false}) async {
    final request = automatic ? _sourceRequest : ++_sourceRequest;
    if (!automatic) {
      _tabController.animateTo(0);
      setState(() => _pendingSource = source);
    }
    try {
      final detail = await _getSourceDetail(source);
      if (!mounted || request != _sourceRequest) return false;
      final line = _testedLines[source] ?? detail.playGroups.indexWhere((group) => group.urls.isNotEmpty);
      if (line < 0 || line >= detail.playGroups.length) {
        throw const FormatException('此站源没有可用的播放线路');
      }
      setState(() {
        _currentSource = detail;
        _lineIndex = line;
        _boundEpisodeIndex(detail);
        _prepareTvBoxPlayback();
      });
      if (!_needsPlaybackResolution(detail)) unawaited(_fetchFullDetail(detail));
      _loadSkipConfig();
      return true;
    } catch (error) {
      if (mounted && request == _sourceRequest && !automatic) _showSourceError(error);
      return false;
    } finally {
      if (mounted && !automatic && request == _sourceRequest) {
        setState(() => _pendingSource = null);
      }
    }
  }

  void _showSourceError(Object error) {
    final message = error is FormatException ? error.message : '站源加载失败，请重试';
    setState(() => _loadingMessage = message);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _prepareTvBoxPlayback() {
    _tvBoxPlayback = null;
    final source = _currentSource;
    final group = _selectedLine;
    if (source == null || !_needsPlaybackResolution(source) || group == null) return;
    final playback = _resolveSource(source, group, _currentEpisodeIndex);
    unawaited(playback.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    _tvBoxPlayback = playback;
  }

  void _loadSkipConfig() async {
    final source = _currentSource;
    if (source == null) return;
    final key = '${source.source}-${source.id}';
    final config = await ref.read(configServiceProvider).getSkipConfigs();
    if (mounted && _currentSource == source) {
      setState(() {
        _skipConfig = config[key] ?? SkipConfig();
      });
    }
  }

  Future<void> _fetchFullDetail(VideoDetail partial) async {
    try {
      final cmsService = ref.read(cmsServiceProvider);
      final configService = ref.read(configServiceProvider);
      final activeSites = await configService.getSites();
      final site = activeSites.firstWhere((s) => s.key == partial.source);
      
      final fullDetail = await cmsService.getDetail(site, partial.id);
      if (fullDetail != null && fullDetail.playGroups.isNotEmpty &&
          fullDetail.playGroups.first.urls.isNotEmpty && mounted &&
          identical(_currentSource, partial)) {
        setState(() {
          final selectedName = _selectedLine?.name;
          final selectedIndex = fullDetail.playGroups.indexWhere((group) => group.name == selectedName);
          _lineIndex = selectedIndex < 0 ? 0 : selectedIndex;
          _currentSource = fullDetail;
          _boundEpisodeIndex(fullDetail);
          // 同步更新缓存列表
          final idx = _availableSources.indexWhere((s) => s.id == partial.id && s.source == partial.source);
          if (idx != -1) _availableSources[idx] = fullDetail;
        });
      }
    } catch (_) {}
  }

  void _playNextEpisode() {
    if (_currentSource == null) return;
    final nextIndex = _currentEpisodeIndex + 1;
    if (nextIndex < _selectedLine!.urls.length) {
      _handlePlayAction(nextIndex);
    }
  }

  Future<void> _savePlayRecord(Duration position, Duration duration, {bool isFinal = false}) async {
    if (_currentSource == null || !mounted) return;
    
    // 只有在进度有实际变化（大于0）或者为了保存最后进度时才记录
    if (position.inSeconds == 0 && duration.inSeconds == 0) return;

    // 如果不是强制保存（isFinal），则每 10 秒保存一次
    if (!isFinal && position.inSeconds % 10 != 0) return;

    final record = PlayRecord(
      title: widget.subject.title,
      sourceName: _currentSource!.sourceName,
      cover: widget.subject.cover,
      year: widget.subject.year ?? '',
      index: _currentEpisodeIndex,
      totalEpisodes: _selectedLine!.urls.length,
      playTime: position.inSeconds,
      totalTime: duration.inSeconds > 0 ? duration.inSeconds : (_initialResumePosition?.toInt() ?? 0),
      saveTime: DateTime.now().millisecondsSinceEpoch,
      searchTitle: widget.subject.title,
      doubanId: _doubanId,
    );
    try {
      Future.microtask(() {
        _historyNotifier.saveRecord(record);
      });
    } catch (e) {
      debugPrint('保存历史记录失败: $e');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tabController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      // 这里的进度保存由 EchoVideoPlayer 的 onProgress 持续进行
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(tvBoxSourcesProvider, (previous, next) {
      if (previous?.hasValue == true && next is AsyncData<List<TvBoxSource>>) {
        unawaited(_addNewStations(next.value));
      }
    });
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.of(context).size.width;
    final isPC = screenWidth > 960;
    final horizontalPadding = isPC ? 48.0 : 24.0;

    return ZenScaffold(
      body: Stack(
        children: [
          Positioned.fill(child: Opacity(opacity: 0.1, child: CoverImage(imageUrl: widget.subject.cover))),
          Positioned.fill(child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 80, sigmaY: 80), child: Container(color: Colors.transparent))),
          CustomScrollView(
            slivers: [
              SliverAppBar(
                backgroundColor: Colors.transparent,
                floating: true,
                pinned: false,
                leading: IconButton(
                  icon: const Icon(LucideIcons.chevronLeft, size: 24),
                  onPressed: () => Navigator.pop(context),
                ),
                title: Text(
                  widget.subject.title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: horizontalPadding, vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildPlayerAndEpisodeSection(theme, isPC, screenWidth),
                      const SizedBox(height: 24),
                      _buildDetailSection(theme, isPC),
                      const SizedBox(height: 80),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPlayerAndEpisodeSection(ThemeData theme, bool isPC, double screenWidth) {
    if (!isPC) {
      return Column(children: [_buildVideoPlayer(theme, false), const SizedBox(height: 20), _buildEpisodePanel(theme, 360)]);
    }
    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 7, child: _buildVideoPlayer(theme, true)),
            const SizedBox(width: 24),
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: _isEpisodeSelectorCollapsed ? 0 : (screenWidth > 1400 ? 400 : 360),
              child: _isEpisodeSelectorCollapsed ? const SizedBox() : _buildEpisodePanel(theme, _calculatePlayerHeight(screenWidth)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: GestureDetector(
            onTap: () => setState(() => _isEpisodeSelectorCollapsed = !_isEpisodeSelectorCollapsed),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(color: theme.colorScheme.surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: theme.dividerColor)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_isEpisodeSelectorCollapsed ? LucideIcons.maximize2 : LucideIcons.minimize2, size: 14, color: theme.colorScheme.secondary),
                    const SizedBox(width: 8),
                    Text(_isEpisodeSelectorCollapsed ? '展开选集' : '收起选集', style: TextStyle(fontSize: 12, color: theme.colorScheme.secondary)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  double _calculatePlayerHeight(double screenWidth) {
    if (screenWidth < 1200) return 400;
    if (screenWidth < 1600) return 520;
    return 640;
  }

  Widget _buildVideoPlayer(ThemeData theme, bool isPC) {
    Widget content;
    
    if (_currentSource == null) {
      content = Stack(
        children: [
          Positioned.fill(child: CoverImage(imageUrl: widget.subject.cover)),
          Container(color: Colors.black.withValues(alpha: 0.6)),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_isSearching || _pendingSource != null || _isOptimizing) ...[
                  const CircularProgressIndicator(color: Colors.white),
                  const SizedBox(height: 16),
                ],
                Text(
                  _pendingSource == null ? _loadingMessage : '正在加载 ${_pendingSource!.sourceName}...',
                  style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
        ],
      );
    } else {
      final source = _currentSource!;
      final group = _selectedLine!;
      final episode = _currentEpisodeIndex;
      final resolution = _tvBoxPlayback;
      final hasNext = episode < group.urls.length - 1;
      void next() {
        if (_currentSource == source && _selectedLine == group &&
            _currentEpisodeIndex == episode && _tvBoxPlayback == resolution) {
          _playNextEpisode();
        }
      }
      Widget player(String url, Map<String, String> headers) => EchoVideoPlayer(
        key: _needsPlaybackResolution(source) ? ValueKey(resolution) : _playerKey,
        url: url,
        httpHeaders: headers,
        probeTvBoxMedia: _needsPlaybackResolution(source),
        onRetry: _needsPlaybackResolution(source) ? () => _handlePlayAction(episode) : null,
        resolvePlaybackFallback: source.isTvBox ? (url) async {
          final station = _tvBoxSources[source.source];
          if (station == null) return null;
          return ref.read(tvBoxServiceProvider).resolveAlternative(
            station, group.name, group.urls[episode], url,
          );
        } : source.isHiker ? (url) async {
          final program = _hikerSources[source.source];
          if (program == null) return null;
          final target = group.urls[episode];
          try {
            return await ref.read(hikerServiceProvider).playback(program, target,
              headers: _hikerDetails[source]?.headers[target] ?? const {}, exclude: url);
          } on FormatException { return null; }
        } : null,
        title: '${widget.subject.title} - ${group.titles[episode]}',
        initialPosition: _initialResumePosition,
        skipConfig: _skipConfig,
        onSkipConfigChange: (newConfig) async {
          await ref.read(configServiceProvider).saveSkipConfig('${source.source}-${source.id}', newConfig);
          if (mounted && _currentSource == source) setState(() => _skipConfig = newConfig);
        },
        hasNextEpisode: hasNext,
        onNextEpisode: hasNext ? next : null,
        onProgress: (pos, dur, {isFinal = false}) {
          if (_currentSource == source && _selectedLine?.name == group.name && _currentEpisodeIndex == episode) {
            _savePlayRecord(pos, dur, isFinal: isFinal);
          }
        },
        onEnded: _autoPlayNext && hasNext ? () {
          if (_autoPlayNext) next();
        } : null,
      );
      content = _needsPlaybackResolution(source)
          ? FutureBuilder<TvBoxPlayback>(
              future: resolution,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator(color: Colors.white));
                }
                if (snapshot.data case final playback?) {
                  return player(playback.url.toString(), playback.headers);
                }
                final error = snapshot.error;
                return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(error is FormatException ? error.message : '无法解析播放地址', style: const TextStyle(color: Colors.white70)),
                  if (error is TvBoxWebPlayback)
                    TextButton(onPressed: () => openTvBoxPlaybackPage(context, error.url), child: const Text('打开播放网页')),
                  TextButton(onPressed: () => _handlePlayAction(episode), child: const Text('重试', style: TextStyle(color: Colors.white))),
                ]));
              },
            )
          : player(group.urls[episode], const {});
    }
    if (_pendingSource != null && _currentSource != null) {
      content = Stack(
        fit: StackFit.expand,
        children: [
          content,
          Positioned(
            top: 12,
            left: 12,
            child: Chip(label: Text('正在加载 ${_pendingSource!.sourceName}...')),
          ),
        ],
      );
    }

    final screenWidth = MediaQuery.of(context).size.width;
    final horizontalPadding = isPC ? 48.0 : 24.0;
    final playerHeight = isPC ? _calculatePlayerHeight(screenWidth) : ((screenWidth - 2 * horizontalPadding) / (16 / 9));

    return Container(
      height: playerHeight,
      decoration: BoxDecoration(
        color: Colors.black, 
        borderRadius: BorderRadius.circular(20), 
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3), 
            blurRadius: 40, 
            offset: const Offset(0, 20)
          )
        ]
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }

  Widget _buildEpisodePanel(ThemeData theme, double height) {
    return Container(
      height: height,
      decoration: BoxDecoration(color: theme.colorScheme.surface, borderRadius: BorderRadius.circular(20), border: Border.all(color: theme.dividerColor)),
      child: Column(
        children: [
          TabBar(
            controller: _tabController,
            indicatorSize: TabBarIndicatorSize.label,
            indicatorColor: theme.colorScheme.primary,
            labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.normal, fontSize: 13),
            tabs: const [Tab(text: '选集'), Tab(text: '源站')],
          ),
          Expanded(child: TabBarView(controller: _tabController, children: [_buildEpisodeTab(theme), _buildSourceTab(theme)])),
        ],
      ),
    );
  }

  Widget _buildDetailSection(ThemeData theme, bool isPC) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isPC) ...[
          SizedBox(width: 200, child: ClipRRect(borderRadius: BorderRadius.circular(16), child: AspectRatio(aspectRatio: 2/3, child: CoverImage(imageUrl: widget.subject.cover)))),
          const SizedBox(width: 48),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(child: Text(widget.subject.title, style: theme.textTheme.displayMedium?.copyWith(fontWeight: FontWeight.w900, fontSize: isPC ? 32 : 24))),
                if ((_fullSubject?.rate ?? widget.subject.rate).isNotEmpty && (_fullSubject?.rate ?? widget.subject.rate) != '0.0') 
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4), 
                    decoration: BoxDecoration(color: Colors.amber.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)), 
                    child: Text('⭐ ${_fullSubject?.rate ?? widget.subject.rate}', style: const TextStyle(color: Colors.amber, fontWeight: FontWeight.bold, fontSize: 14))
                  ),
              ]),
              const SizedBox(height: 16),
              Wrap(spacing: 12, runSpacing: 8, children: [
                if (widget.subject.year != null && widget.subject.year!.isNotEmpty) 
                  _buildInfoBadge(widget.subject.year!, theme),
                if (_currentSource != null) 
                  _buildInfoBadge(
                    _currentSource!.sourceName, 
                    theme, 
                    isAccent: true,
                    onTap: () => _tabController.animateTo(1)
                  ),
                if (_currentSource != null)
                  _buildInfoBadge('${_selectedLine!.urls.length} 集', theme)
                else if (_isSearching)
                  Container(
                    width: 60,
                    height: 24,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
              ]),
              const SizedBox(height: 24),
              _buildDescriptionSection(theme),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDescriptionSection(ThemeData theme) {
    final String? description = _fullSubject?.description ?? widget.subject.description;
    
    if (description != null && description.isNotEmpty) {
      return Text(
        description, 
        style: theme.textTheme.bodyLarge?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.7), 
          height: 1.8, 
          fontSize: 15
        )
      );
    }

    if (!_isDetailLoading) {
       return Text(
        '暂无详情介绍',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildInfoBadge(String text, ThemeData theme, {bool isAccent = false, VoidCallback? onTap}) {
    return MouseRegion(
      cursor: onTap != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: isAccent ? theme.colorScheme.primary.withValues(alpha: 0.1) : theme.colorScheme.onSurface.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(8)
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: isAccent ? theme.colorScheme.primary : theme.colorScheme.secondary
            )
          )
        ),
      ),
    );
  }

  Widget _buildEpisodeTab(ThemeData theme) {
    if (_isSearching && _availableSources.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(strokeWidth: 2),
            const SizedBox(height: 20),
            Text('正在全网搜索播放源...', style: TextStyle(color: theme.colorScheme.secondary, fontSize: 13)),
          ],
        ),
      );
    }
    
    // 如果仍在搜索但已经有部分结果，或者搜索已结束但没结果
    if (_currentSource == null) {
      if (_isSearching) {
        return const Center(child: CircularProgressIndicator(strokeWidth: 2));
      }
      return Center(child: Text(_noSitesConfigured ? '未配置有效视频源' : '暂无资源'));
    }
    
    final source = _currentSource!;
    final group = _selectedLine!;
    
    return Stack(
      children: [
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: _buildSourcePicker(source),
            ),
            if (VideoResultGrouping.bySource(_availableSources)[VideoResultGrouping.sourceKey(source)]!.length > 1)
              Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: _buildVersionPicker(source)),
            if (source.playGroups.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: PlaybackLinePicker(
                  lines: source.playGroups,
                  selected: _lineIndex,
                  onSelected: (index) => setState(() {
                    _lineIndex = index;
                    _boundEpisodeIndex(source);
                    _prepareTvBoxPlayback();
                  }),
                ),
              ),
            // 操控栏：自动播放 & 排序
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // 自动播放开关
                  InkWell(
                    onTap: () => setState(() => _autoPlayNext = !_autoPlayNext),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: _autoPlayNext ? theme.colorScheme.primary.withValues(alpha: 0.1) : theme.colorScheme.onSurface.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              _autoPlayNext ? LucideIcons.playCircle : LucideIcons.stopCircle, 
                              size: 14, 
                              color: _autoPlayNext ? theme.colorScheme.primary : theme.colorScheme.secondary
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '自动连播: ${_autoPlayNext ? "开" : "关"}', 
                              style: TextStyle(
                                fontSize: 11, 
                                fontWeight: FontWeight.bold,
                                color: _autoPlayNext ? theme.colorScheme.primary : theme.colorScheme.secondary
                              )
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // 排序切换
                  InkWell(
                    onTap: () => setState(() => _descending = !_descending),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: Row(
                        children: [
                          Icon(LucideIcons.arrowUpDown, size: 14, color: theme.colorScheme.primary),
                          const SizedBox(width: 6),
                          Text(
                            _descending ? '倒序' : '正序', 
                            style: TextStyle(
                              fontSize: 12, 
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.primary
                            )
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 16, indent: 16, endIndent: 16),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: List.generate(group.urls.length, (i) {
                    final index = _descending ? (group.urls.length - 1 - i) : i;
                    final isCurrent = _currentEpisodeIndex == index;
                    final title = group.titles[index];
                    
                    return InkWell(
                      onTap: () => _handlePlayAction(index),
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          constraints: const BoxConstraints(minWidth: 60),
                          decoration: BoxDecoration(
                            color: isCurrent ? theme.colorScheme.primary : theme.colorScheme.onSurface.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            title,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12, 
                              fontWeight: FontWeight.bold, 
                              color: isCurrent ? (theme.brightness == Brightness.dark ? Colors.black : Colors.white) : theme.colorScheme.onSurface
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSourcePicker(VideoDetail selected) {
    final groups = VideoResultGrouping.bySource(_availableSources);
    final selectedKey = VideoResultGrouping.sourceKey(selected);
    return SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
      for (final entry in groups.entries)
        Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(
          label: Text(entry.value.first.sourceName), selected: entry.key == selectedKey,
          onSelected: (choose) { if (choose && entry.key != selectedKey) _switchSource(entry.value.first); },
        )),
    ]));
  }

  Widget _buildVersionPicker(VideoDetail selected) {
    final versions = VideoResultGrouping.bySource(_availableSources)[VideoResultGrouping.sourceKey(selected)]!;
    return SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
      for (var i = 0; i < versions.length; i++)
        Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(
          label: Text('资源 ${i + 1} · ${versions[i].title}'),
          selected: versions[i] == selected,
          onSelected: (choose) { if (choose && versions[i] != selected) _switchSource(versions[i]); },
        )),
    ]));
  }

  Widget _buildSourceTab(ThemeData theme) {
    if (_availableSources.isEmpty && _isSearching) return const Center(child: CircularProgressIndicator());
    if (_availableSources.isEmpty) return Center(child: Text(_noSitesConfigured ? '未配置有效视频源' : '未搜到资源'));
    String statusText = '资源已就绪，选择即可播放';
    if (_isSearching) {
      statusText = '正在全网搜索源站...';
    } else if (_isOptimizing) {
      statusText = '正在并发检测线路...';
    }
    final currentSource = _currentSource;
    final sourceGroups = VideoResultGrouping.bySource(_availableSources);
    final otherSources = sourceGroups.values
        .where((items) => currentSource == null ||
            VideoResultGrouping.sourceKey(items.first) != VideoResultGrouping.sourceKey(currentSource))
        .map((items) => items.reduce((a, b) => (_scoreMap[a] ?? -1) >= (_scoreMap[b] ?? -1) ? a : b))
        .toList();
    otherSources.sort((a, b) => (_scoreMap[b] ?? -1.0).compareTo(_scoreMap[a] ?? -1.0));
    return Column(
      children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(statusText, style: TextStyle(fontSize: 11, color: theme.colorScheme.secondary.withValues(alpha: 0.6))), GestureDetector(onTap: () => _queueProbes(_availableSources, refresh: true), child: MouseRegion(cursor: SystemMouseCursors.click, child: Row(children: [Icon(LucideIcons.refreshCw, size: 12, color: theme.colorScheme.primary), const SizedBox(width: 4), Text('重新测速', style: TextStyle(fontSize: 11, color: theme.colorScheme.primary, fontWeight: FontWeight.bold))])))])),
        Expanded(child: ListView(padding: const EdgeInsets.all(12), children: [if (currentSource != null) ...[_buildSourceCard(theme, currentSource, isSelected: true), if (otherSources.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8), child: Row(children: [Expanded(child: Divider(color: theme.dividerColor)), const Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Text('优选推荐', style: TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.bold))), Expanded(child: Divider(color: theme.dividerColor))]))], ...otherSources.map((res) => Padding(padding: const EdgeInsets.only(bottom: 8), child: _buildSourceCard(theme, res, isSelected: false)))]))
      ],
    );
  }

  Widget _buildSourceCard(ThemeData theme, VideoDetail res, {required bool isSelected}) {
    final quality = _qualityInfoMap[res];
    final score = _scoreMap[res];
    final testing = _probes.contains(res) || _probeQueue.contains(res);
    return InkWell(
      onTap: () => _switchSource(res),
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(duration: const Duration(milliseconds: 300), padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12), decoration: BoxDecoration(color: isSelected ? theme.colorScheme.primary.withValues(alpha: 0.08) : theme.colorScheme.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: isSelected ? theme.colorScheme.primary.withValues(alpha: 0.4) : theme.dividerColor.withValues(alpha: 0.5), width: isSelected ? 1.5 : 1)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Expanded(child: Row(children: [Flexible(child: Text(res.sourceName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: isSelected ? FontWeight.w900 : FontWeight.bold, fontSize: 14))), if (score != null && score >= 90) ...[const SizedBox(width: 6), Container(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1), decoration: BoxDecoration(color: Colors.orange.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(4)), child: const Text('推荐', style: TextStyle(color: Colors.orange, fontSize: 8, fontWeight: FontWeight.bold)))], if (quality != null && !quality.hasError) ...[const SizedBox(width: 6), _buildQualityBadge(quality.quality)]])),
              if (isSelected) Icon(LucideIcons.checkCircle2, size: 16, color: theme.colorScheme.primary),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Text((VideoResultGrouping.bySource(_availableSources)[VideoResultGrouping.sourceKey(res)]?.length ?? 1) > 1 ? '${VideoResultGrouping.bySource(_availableSources)[VideoResultGrouping.sourceKey(res)]!.length} 个资源版本' : res.playGroups.isEmpty ? '选择后加载选集' : '${res.playGroups.first.urls.length} 集', style: TextStyle(fontSize: 11, color: theme.colorScheme.secondary.withValues(alpha: 0.6), fontWeight: FontWeight.w500)),
              const SizedBox(width: 16),
              if (quality != null && !quality.hasError) ...[_buildStatItem(LucideIcons.gauge, quality.loadSpeed, Colors.green), const SizedBox(width: 16), _buildStatItem(LucideIcons.activity, '${quality.pingTime}ms', Colors.orange)]
              else _buildStatItem(LucideIcons.gauge, testing ? '测速中' : quality?.hasError == true ? '检测失败' : '可选', Colors.green),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _buildQualityBadge(String quality) {
    Color color = Colors.green;
    if (quality.contains('4K')) color = Colors.purple;
    if (quality.contains('SD')) color = Colors.orange;
    return Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(4)), child: Text(quality, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.bold)));
  }

  Widget _buildStatItem(IconData icon, String text, Color color) {
    final bool isTesting = text == '测速中';
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 11, color: isTesting ? Colors.grey.withValues(alpha: 0.5) : color.withValues(alpha: 0.8)),
      const SizedBox(width: 4),
      isTesting ? SizedBox(width: 30, height: 2, child: LinearProgressIndicator(backgroundColor: Colors.transparent, color: color.withValues(alpha: 0.3))) : Text(text, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600, fontFamily: 'monospace')),
    ]);
  }
}
