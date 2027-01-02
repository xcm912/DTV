import 'dart:ui';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:go_router/go_router.dart';
import 'package:dio/dio.dart';
import '../models/movie.dart';
import '../models/site.dart';
import '../services/cms_service.dart';
import '../services/episode_label.dart';
import '../services/video_result_grouping.dart';
import '../services/douban_service.dart';
import '../services/config_service.dart';
import '../providers/favorites_provider.dart';
import '../providers/history_provider.dart';
import '../widgets/favorite_button.dart';
import '../services/video_quality_service.dart';
import '../services/source_optimizer_service.dart';
import '../services/tvbox_service.dart';
import '../services/tmdb_service.dart';
import '../services/catpaw_service.dart';
import '../services/hiker_service.dart';
import '../services/web_source_discovery.dart';
import '../services/web_source_service.dart';
import 'tvbox.dart' show openTvBoxPlaybackPage;
import '../widgets/cover_image.dart';
import '../widgets/zen_ui.dart';
import '../widgets/video_player.dart';
import '../widgets/playback_line_picker.dart';
import '../widgets/remote_action.dart';
import '../providers/android_tv_provider.dart';

part 'video_detail_tv.dart';
part 'video_detail_mobile.dart';

/// Open the detail page. On TV and on phone/tablet (iOS/Android
/// non-TV) it is pushed on the root navigator so the shell sidebar
/// disappears and the detail page is fully immersive (Jason真机
/// 反馈：iPad 横屏详情页左边的分类栏不要）; back returns to the
/// shell with its sidebar and focus memory intact. Windows keeps
/// the in-shell push exactly as before.
Future<void> openVideoDetailPage(
  BuildContext context,
  WidgetRef ref, {
  required DoubanSubject subject,
  List<VideoDetail> searchResults = const [],
  VideoDetail? preferredSource,
}) {
  final tv = isTvMode(context, ref.read(androidTvProvider).value ?? false);
  final platform = Theme.of(context).platform;
  final mobile =
      !tv &&
      (platform == TargetPlatform.iOS || platform == TargetPlatform.android);
  return Navigator.of(context, rootNavigator: tv || mobile).push(
    MaterialPageRoute<void>(
      builder: (_) => VideoDetailPage(
        subject: subject,
        searchResults: searchResults,
        preferredSource: preferredSource,
      ),
    ),
  );
}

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

class _VideoDetailPageState extends ConsumerState<VideoDetailPage>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  late TabController _tabController;
  late HistoryNotifier _historyNotifier;

  DoubanSubject? _fullSubject;
  bool _isDetailLoading = true;
  String _doubanId = '';

  // 核心数据
  final List<VideoDetail> _availableSources = [];
  final _seenSearchResults = <VideoDetail>{};
  final Map<String, TvBoxSource> _tvBoxSources = {};
  final Map<String, CatPawSource> _catPawSources = {};
  final _webSources = <String, WebSource>{};
  final _hikerSources = <String, HikerSource>{};
  final _hikerDetails = <VideoDetail, HikerDetail>{};
  VideoDetail? _currentSource;
  VideoDetail? _pendingSource;
  int _lineIndex = 0;
  int _sourceRequest = 0;
  // Bumped on every explicit play/retry so the player reinitializes
  // even when the URL string is unchanged (stale signed CMS URLs
  // otherwise keep the old error state forever).
  int _playbackRevision = 0;
  Future<TvBoxPlayback>? _tvBoxPlayback;
  PlayGroup? get _selectedLine => _currentSource?.playGroups[_lineIndex];
  int _currentEpisodeIndex = 0;
  Size? _videoSize;
  final _failedPlaybackUrls = <String>{};
  double? _initialResumePosition;
  bool _autoPlayNext = true;
  SkipConfig _skipConfig = SkipConfig();

  // 状态跟踪
  String _loadingMessage = '正在搜索播放源...';
  bool _isSearching = true;
  bool _noSitesConfigured = false;
  bool _isOptimizing = false;
  bool _autoSelecting = false;
  Timer? _autoSelectionTimer;
  final _pageEnteredAt = DateTime.now();
  Timer? _backgroundProbeTimer;
  // Coalesces probe-result rebuilds: every measured source used to
  // setState the whole page (blur backdrop + episode Wrap + source
  // cards), which stuttered badly on Windows while entering.
  Timer? _probeUiTimer;
  int _lastTabIndex = 0;
  bool _descending = false;
  bool _isEpisodeSelectorCollapsed = false;
  bool get _hasSelectedResults =>
      widget.searchResults.isNotEmpty || widget.preferredSource != null;

  final _scoreMap = <VideoDetail, double>{};
  final _qualityInfoMap = <VideoDetail, VideoQualityInfo>{};
  final _samples =
      <VideoDetail, ({int line, int episode, TvBoxPlayback playback})>{};
  final _autoAttempted = <VideoDetail>{};
  final _probeQueue = <VideoDetail>[];
  final _probes = <VideoDetail>{};
  final _probeTokens = <VideoDetail, CancelToken>{};
  bool _probesPaused = false;
  final _tvBoxDetails = <VideoDetail, Future<VideoDetail>>{};

  final GlobalKey<EchoVideoPlayerState> _playerKey =
      GlobalKey<EchoVideoPlayerState>();

  // Remote focus for the episode/source panel: explicit nodes so D-pad
  // down from a tab lands in that tab's content (previously traversal
  // jumped to the collapse button below the panel) and up from the top
  // of the content returns to the tab.
  final _panelTabFocus = [FocusNode(), FocusNode()];
  final _episodeFocus = <int, FocusNode>{};
  final _sourceFocus = <VideoDetail, FocusNode>{};

  // TV batch A: explicit big play button owns initial focus and is
  // the fullscreen entry; the preview player no longer has to be
  // focused to go fullscreen. All uses are isTvMode-gated.
  final _tvPlayFocus = FocusNode(debugLabel: 'tv-detail-play');
  final _collapseFocus = FocusNode(debugLabel: 'tv-detail-collapse');
  final _backFocus = FocusNode(debugLabel: 'tv-detail-back');
  // TV batch B: zone focus nodes for the TV-only layout
  // (video_detail_tv.dart). All uses are isTvMode-gated.
  final _tvDescBtnFocus = FocusNode(debugLabel: 'tv-detail-desc-btn');
  final _tvSourcesBtnFocus = FocusNode(debugLabel: 'tv-detail-sources-btn');
  final _tvFavoriteFocus = FocusNode(debugLabel: 'tv-detail-favorite');
  final _tvAutoplayFocus = FocusNode(debugLabel: 'tv-detail-autoplay');
  final _tvSortFocus = FocusNode(debugLabel: 'tv-detail-sort');
  final _tvDescFocus = FocusNode(debugLabel: 'tv-detail-cast-empty');
  final _tvCastFocus = <int, FocusNode>{};
  final _tvLineFocus = <int, FocusNode>{};
  final _tvVersionFocus = <VideoDetail, FocusNode>{};
  final _tvZoneMemory = <int, FocusNode>{};
  bool _isFavorite = false;
  // TMDB backdrop art for the TV detail background; null keeps the
  // blurred poster backdrop (no match / offline / TMDB disabled).
  String? _tmdbBackdropUrl;
  // Mobile detail (phone/tablet): TMDB rich details, poster-first
  // layout until the user taps play / an episode.
  TmdbDetails? _tmdbDetails;
  bool _mobileTmdbRequested = false;
  bool _mobileDescExpanded = false;
  final _mobileScrollController = ScrollController();
  bool _tvPlayInitialClaimed = false;
  bool _tvPlayReadyClaimed = false;
  bool _tvFullscreen = false;
  Timer? _tvFullscreenRetryTimer;

  FocusNode _episodeNode(int index) =>
      _episodeFocus.putIfAbsent(index, FocusNode.new);
  FocusNode _sourceNode(VideoDetail source) =>
      _sourceFocus.putIfAbsent(source, FocusNode.new);
  FocusNode _tvLineNode(int index) =>
      _tvLineFocus.putIfAbsent(index, FocusNode.new);
  FocusNode _tvVersionNode(VideoDetail source) =>
      _tvVersionFocus.putIfAbsent(source, FocusNode.new);

  /// setState for the TV layout extension (part file).
  void _refresh(VoidCallback fn) => setState(fn);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    // Only the selected-tab styling / ExcludeFocus depend on the
    // index; rebuilding the whole page on every animation tick
    // (blur backdrop, episode Wrap, player) made tab switches and
    // page entry stutter on Windows.
    _tabController.addListener(() {
      if (!mounted || _tabController.index == _lastTabIndex) return;
      _lastTabIndex = _tabController.index;
      setState(() {});
    });
    WidgetsBinding.instance.addObserver(this);
    _doubanId = widget.subject.id;
    // Let the route transition and first frame finish before the
    // search/probe storm starts competing for the UI thread
    // (Jason Win真机：进入播放页面非常卡）.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _checkHistoryAndLoadData();
      unawaited(_loadTvFavorite());
      if (_isTv) unawaited(_loadTmdbBackdrop());
    });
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
      (r) =>
          r.searchTitle == widget.subject.title &&
          (widget.preferredSource == null ||
              r.sourceName == widget.preferredSource!.sourceName),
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
        searchTitle: '',
      ),
    );

    if (record.title.isNotEmpty) {
      debugPrint('找到历史记录：第 ${record.index} 集，进度 ${record.playTime}s');
      setState(() {
        _currentEpisodeIndex = record.index;
        _initialResumePosition = record.playTime.toDouble();
        if (_doubanId.isEmpty &&
            record.doubanId != null &&
            record.doubanId!.isNotEmpty) {
          _doubanId = record.doubanId!;
        }
      });
    }

    // 2. 正常加载数据
    unawaited(_loadData());
  }

  Future<void> _loadData() async {
    if (_hasSelectedResults) {
      await _loadSelectedResults();
      return;
    }
    final cmsService = ref.read(cmsServiceProvider);
    final configService = ref.read(configServiceProvider);
    final tvBox = ref.read(tvBoxServiceProvider);
    final web = ref.read(webSourceServiceProvider);
    final hiker = ref.read(hikerServiceProvider);
    final catPaw = ref.read(catPawServiceProvider);
    unawaited(_loadMetadata());

    final cmsSites = configService.getSites().catchError(
      (Object _) => <SiteConfig>[],
    );
    final stations = tvBox.sources().catchError((Object _) => <TvBoxSource>[]);
    final websites = web.sources().catchError((Object _) => <WebSource>[]);
    final programs = hiker.sources().catchError((Object _) => <HikerSource>[]);
    final cats = catPaw.sources().catchError((Object _) => <CatPawSource>[]);
    final sites = (await cmsSites).where((site) => !site.disabled);
    final tvBoxSources = (await stations).where((source) => source.enabled);
    final webSources = (await websites).where((source) => source.enabled);
    final hikerSources = (await programs).where((source) => source.enabled);
    final catSources = (await cats).where((source) => source.enabled);
    if (!mounted) return;
    _tvBoxSources.addEntries(
      tvBoxSources.map((source) => MapEntry(source.id, source)),
    );
    _webSources.addEntries(
      webSources.map((source) => MapEntry(source.id, source)),
    );
    _hikerSources.addEntries(
      hikerSources.map((source) => MapEntry(source.id, source)),
    );
    _catPawSources.addEntries(
      catSources.map((source) => MapEntry(source.id, source)),
    );

    final title = _normalizeTitle(widget.subject.title);
    await for (final results in cmsService.searchAllStream(
      sites.toList(),
      widget.subject.title,
      // Detail only needs each station's matching title; extra
      // pages tripled relay requests and throttled the aggregate
      // (Jason 1.1.88: 几十个源只出来几个).
      maxPages: 1,
      extraSources: [
        for (final source in tvBoxSources)
          () => tvBox.search(source, widget.subject.title),
      ],
      catPawSources: [
        for (final source in catSources)
          () => catPaw.search(source, widget.subject.title),
      ],
      miniProgramSources: [
        for (final source in hikerSources)
          () => hiker.search(source, widget.subject.title),
      ],
      webSources: [
        for (final source in webSources)
          () => web.search(source, widget.subject.title),
      ],
    )) {
      if (!mounted) return;
      // Stream publishes cumulative results; filter only the
      // newly arrived ones instead of re-scanning 800+ versions
      // on every publish (Jason 1.1.88: 进详情卡).
      _addSources(
        results.where(_seenSearchResults.add).where((video) {
          final candidate = _normalizeTitle(video.title);
          final year = widget.subject.year;
          return candidate.isNotEmpty &&
              (candidate.contains(title) || title.contains(candidate)) &&
              (year == null ||
                  year.isEmpty ||
                  video.year == null ||
                  video.year!.isEmpty ||
                  video.year == year);
        }),
      );
    }
    if (!mounted) return;
    setState(() {
      _isSearching = false;
      _noSitesConfigured =
          sites.isEmpty &&
          _tvBoxSources.isEmpty &&
          _webSources.isEmpty &&
          _hikerSources.isEmpty &&
          _catPawSources.isEmpty;
      if (_availableSources.isEmpty) {
        _loadingMessage = _noSitesConfigured ? '未配置有效视频源' : '未搜到可用资源';
      }
    });
    _maybeStartAutomaticPlayback();
  }

  Future<void> _loadSelectedResults() async {
    final preferred = widget.preferredSource;
    final candidates = {
      ...widget.searchResults,
      if (preferred != null) preferred,
    };
    final (stations, websites, programs, cats) = await (
      candidates.any((video) => video.isTvBox)
          ? ref
                .read(tvBoxServiceProvider)
                .sources()
                .catchError((Object _) => <TvBoxSource>[])
          : Future.value(<TvBoxSource>[]),
      candidates.any((video) => video.isWebSource)
          ? ref
                .read(webSourceServiceProvider)
                .sources()
                .catchError((Object _) => <WebSource>[])
          : Future.value(<WebSource>[]),
      candidates.any((video) => video.isHiker)
          ? ref
                .read(hikerServiceProvider)
                .sources()
                .catchError((Object _) => <HikerSource>[])
          : Future.value(<HikerSource>[]),
      candidates.any((video) => video.isCatPaw)
          ? ref
                .read(catPawServiceProvider)
                .sources()
                .catchError((Object _) => <CatPawSource>[])
          : Future.value(<CatPawSource>[]),
    ).wait;
    if (!mounted) return;
    _tvBoxSources.addEntries(
      stations
          .where((source) => source.enabled)
          .map((source) => MapEntry(source.id, source)),
    );
    _webSources.addEntries(
      websites
          .where((source) => source.enabled)
          .map((source) => MapEntry(source.id, source)),
    );
    _hikerSources.addEntries(
      programs
          .where((source) => source.enabled)
          .map((source) => MapEntry(source.id, source)),
    );
    _catPawSources.addEntries(
      cats
          .where((source) => source.enabled)
          .map((source) => MapEntry(source.id, source)),
    );

    final available = candidates
        .where(
          (video) =>
              (!video.isTvBox || _tvBoxSources.containsKey(video.source)) &&
              (!video.isCatPaw || _catPawSources.containsKey(video.source)) &&
              (!video.isWebSource || _webSources.containsKey(video.source)) &&
              (!video.isHiker || _hikerSources.containsKey(video.source)),
        )
        .toList();
    setState(() {
      _isSearching = false;
      _isDetailLoading = false;
      _loadingMessage = available.isEmpty ? '此站源已停用或删除' : '正在加载资源...';
      _availableSources.addAll(available);
    });
    if (available.isEmpty) return;
    if (preferred != null && available.contains(preferred)) {
      await _switchSource(preferred);
    } else if (available.length == 1) {
      await _switchSource(available.single);
    } else {
      _queueProbes(available);
    }
  }

  static String _normalizeTitle(String title) =>
      title.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  Future<void> _addNewStations(
    List<TvBoxSource> stations, {
    bool catPaw = false,
  }) async {
    final Map<String, TvBoxSource> sourceMap = catPaw
        ? _catPawSources
        : _tvBoxSources;
    final additions = stations
        .where(
          (station) => station.enabled && !sourceMap.containsKey(station.id),
        )
        .toList();
    if (additions.isEmpty) return;
    final TvBoxService service = catPaw
        ? ref.read(catPawServiceProvider)
        : ref.read(tvBoxServiceProvider);
    final title = _normalizeTitle(widget.subject.title);
    for (final station in additions) {
      sourceMap[station.id] = station;
    }
    await Future.wait(
      additions.map((station) async {
        try {
          final videos = await service.search(station, widget.subject.title);
          if (!mounted) return;
          _addSources(
            videos.where((video) {
              final candidate = _normalizeTitle(video.title);
              final year = widget.subject.year;
              return candidate.isNotEmpty &&
                  (candidate.contains(title) || title.contains(candidate)) &&
                  (year == null ||
                      year.isEmpty ||
                      video.year == null ||
                      video.year!.isEmpty ||
                      video.year == year);
            }),
          );
        } catch (_) {
          if (mounted && identical(sourceMap[station.id], station)) {
            sourceMap.remove(station.id);
          }
        }
      }),
    );
  }

  Future<void> _loadMetadata() async {
    final service = ref.read(doubanServiceProvider);
    try {
      if (_doubanId.isEmpty) {
        final results = await service.search(widget.subject.title);
        if (!mounted) return;
        final normalized = _normalizeTitle(widget.subject.title);
        _doubanId =
            results
                .where((item) => _normalizeTitle(item.title) == normalized)
                .firstOrNull
                ?.id ??
            '';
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

  void _addSources(Iterable<VideoDetail> sources) {
    final seen = _availableSources.toSet();
    final added = sources.where(seen.add).toList();
    if (added.isEmpty) return;
    setState(() => _availableSources.addAll(added));
    _queueProbes(added);
  }

  bool get _canAutoSelect =>
      mounted && _sourceRequest == 0 && _currentSource == null;

  void _maybeStartAutomaticPlayback() {
    if (!_canAutoSelect ||
        _autoSelecting ||
        !_availableSources.any((source) => !_autoAttempted.contains(source))) {
      return;
    }
    final measured = _qualityInfoMap.values
        .where((quality) => !quality.hasError)
        .toList();
    // One clearly fast source is enough to start; three
    // measured sources are enough to rank. The 1.2s probe
    // window runs from page entry, not from first results:
    // a slow search used to pay search time + a fresh 1.2s
    // floor on top (Jason: 采集转圈很久).
    final enoughMeasured =
        measured.length >= 3 ||
        measured.any((quality) => quality.speedKBps >= 500);
    // 600ms, not 1.2s (Jason 1.1.81: 采集起播一直转圈): the
    // collection search itself takes ~1s+ on real CMS APIs
    // (measured 非凡 search 1.1–1.3s), so by the time the first
    // playable source lands the ranking window has usually
    // already elapsed; a longer floor only added spinner time
    // when results arrived fast. Playback first, probes keep
    // ranking the rest in the background.
    final windowLeft =
        const Duration(milliseconds: 600) -
        DateTime.now().difference(_pageEnteredAt);
    if ((_isSearching || _isOptimizing) &&
        !enoughMeasured &&
        windowLeft > Duration.zero) {
      _autoSelectionTimer ??= Timer(windowLeft, () {
        unawaited(_startAutomaticPlayback());
      });
    } else {
      unawaited(_startAutomaticPlayback());
    }
  }

  int _compareSpeed(VideoDetail a, VideoDetail b) {
    final left = _qualityInfoMap[a];
    final right = _qualityInfoMap[b];
    double speed(VideoQualityInfo? value) =>
        value == null || value.hasError ? -1 : value.speedKBps;
    final comparison = speed(right).compareTo(speed(left));
    if (comparison != 0) return comparison;
    return (left?.pingTime ?? 9999).compareTo(right?.pingTime ?? 9999);
  }

  Future<void> _startAutomaticPlayback() async {
    _autoSelectionTimer?.cancel();
    _autoSelectionTimer = null;
    if (!_canAutoSelect || _autoSelecting) return;
    _autoSelecting = true;
    final ranked =
        _availableSources.indexed
            .where((entry) => !_autoAttempted.contains(entry.$2))
            .toList()
          ..sort((a, b) {
            // Fastest measured source first (speed, then latency);
            // unmeasured/errored sources fall back to readiness order.
            // A manual pick sets _currentSource/_sourceRequest, which
            // disables auto-selection entirely, so it always wins.
            final speed = _compareSpeed(a.$2, b.$2);
            if (speed != 0) return speed;
            int readiness(VideoDetail source) {
              if (_samples.containsKey(source)) return 2;
              return !_needsPlaybackResolution(source) &&
                      source.playGroups.isNotEmpty
                  ? 1
                  : 0;
            }

            final available = readiness(b.$2).compareTo(readiness(a.$2));
            if (available != 0) return available;
            final ready = (b.$2.playGroups.isNotEmpty ? 1 : 0).compareTo(
              a.$2.playGroups.isNotEmpty ? 1 : 0,
            );
            return ready == 0 ? a.$1.compareTo(b.$1) : ready;
          });
    try {
      for (final (_, source) in ranked) {
        if (!_canAutoSelect) return;
        _autoAttempted.add(source);
        if (await _switchSource(source, automatic: true)) return;
      }
      if (_canAutoSelect) {
        setState(() => _loadingMessage = '没有可用线路，请在源站中重试');
      }
    } finally {
      _autoSelecting = false;
      _maybeStartAutomaticPlayback();
    }
  }

  void _queueProbes(Iterable<VideoDetail> sources, {bool refresh = false}) {
    if (_probesPaused && !refresh) return;
    if (refresh) {
      // Manual re-probe is explicit user intent; it still runs one
      // at a time while something is playing.
      _probesPaused = false;
      _backgroundProbeTimer?.cancel();
    }
    // Probes keep running in the background after playback starts
    // (Jason真机：源站全是「待测速」). Previously _switchSource
    // cancelled every probe and this guard blocked sources that
    // arrived after autoplay, so they never got measured.
    final queuedStations = {
      ..._probes.map(VideoResultGrouping.sourceKey),
      ..._probeQueue.map(VideoResultGrouping.sourceKey),
      if (!refresh) ..._qualityInfoMap.keys.map(VideoResultGrouping.sourceKey),
    };
    for (final source in sources) {
      // Never probe the playing source itself: duplicate playlist/
      // segment requests to the same CMS CDN throttle or break the
      // live stream (Jason真机：1.1.38 采集源又不能播放).
      // One probe per station, queue capped: aggregates carry
      // 800+ versions of ~44 stations and probing every version
      // kept the queue (and CDN load) running for minutes
      // (Jason 1.1.88: 起播慢卡顿).
      if (source == _currentSource ||
          _probes.contains(source) ||
          _probeQueue.contains(source) ||
          _probeQueue.length >= 80 ||
          !refresh && _qualityInfoMap.containsKey(source) ||
          !queuedStations.add(VideoResultGrouping.sourceKey(source))) {
        continue;
      }
      if (refresh) {
        _qualityInfoMap.remove(source);
        _scoreMap.remove(source);
        _samples.remove(source);
      }
      _probeQueue.add(source);
    }
    final visitedStations = {
      ..._probes.map(VideoResultGrouping.sourceKey),
      ..._qualityInfoMap.keys.map(VideoResultGrouping.sourceKey),
    };
    // Modest concurrency before playback: six simultaneous segment
    // downloads hammered the same collection CDNs the player was
    // about to open. While playing, strictly one at a time: 1.1.38
    // ran 3 concurrent probes over every line of every source and
    // collection (CMS) playback broke under the extra CDN load.
    // Two, not four, before playback (Jason 1.1.81 起播转圈):
    // each probe downloads a playlist plus up to 256KB of
    // segment from the same collection CDNs the player is about
    // to open; four at once starved the first frame on TV-box
    // networks. Ranking still completes in the background.
    final concurrency = _currentSource == null ? 2 : 1;
    while (_probes.length < concurrency && _probeQueue.isNotEmpty) {
      final index = _probeQueue.indexWhere(
        (source) =>
            !visitedStations.contains(VideoResultGrouping.sourceKey(source)),
      );
      final source = _probeQueue.removeAt(index < 0 ? 0 : index);
      visitedStations.add(VideoResultGrouping.sourceKey(source));
      _probes.add(source);
      unawaited(_runProbe(source));
    }
    if (_isOptimizing != _probes.isNotEmpty) {
      setState(() => _isOptimizing = _probes.isNotEmpty);
    }
    _maybeStartAutomaticPlayback();
  }

  /// Batch probe-result UI updates to at most ~4/second. Playback
  /// decisions read the maps directly and are not delayed.
  void _scheduleProbeUiRefresh() {
    if (_probeUiTimer?.isActive == true) return;
    _probeUiTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() {});
    });
  }

  Future<void> _runProbe(VideoDetail source) async {
    final token = _probeTokens[source] = CancelToken();
    var quality = VideoQualityInfo.error();
    try {
      final detail = await _getSourceDetail(source);
      if (!mounted || token.isCancelled) return;
      final service = ref.read(videoQualityServiceProvider);
      // Measure only the first usable line per source, always.
      // Walking every line serially (up to 4s each) made probing
      // take tens of seconds per source (Jason: 测速很慢); line
      // choice inside one source rarely changes the ranking.
      final lineLimit =
          detail.playGroups.indexWhere((g) => g.urls.isNotEmpty) + 1;
      for (var lineIndex = 0; lineIndex < lineLimit; lineIndex++) {
        if (token.isCancelled) return;
        final group = detail.playGroups[lineIndex];
        if (group.urls.isEmpty) continue;
        final episode =
            _currentEpisodeIndex >= 0 &&
                _currentEpisodeIndex < group.urls.length
            ? _currentEpisodeIndex
            : 0;
        try {
          final active =
              source == _currentSource &&
              lineIndex == _lineIndex &&
              episode == _currentEpisodeIndex;
          final playback = _needsPlaybackResolution(source)
              ? await ((active ? _tvBoxPlayback : null) ??
                    _resolveSource(detail, group, episode))
              : (
                  url: Uri.parse(group.urls[episode]),
                  headers: const <String, String>{},
                );
          if (!mounted || token.isCancelled) return;
          final measured = await service.detectQuality(
            playback.url.toString(),
            headers: playback.headers,
            cancelToken: token,
          );
          if (!mounted || token.isCancelled) return;
          if (!measured.hasError &&
              (quality.hasError ||
                  measured.speedKBps > quality.speedKBps ||
                  measured.speedKBps == quality.speedKBps &&
                      measured.pingTime < quality.pingTime)) {
            quality = measured;
            _samples[source] = (
              line: lineIndex,
              episode: episode,
              playback: playback,
            );
            _qualityInfoMap[source] = measured;
            _scheduleProbeUiRefresh();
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
        _probeTokens.remove(source);
        if (!token.isCancelled || !quality.hasError) {
          _qualityInfoMap[source] = quality;
        }
        final scores = ref
            .read(sourceOptimizerServiceProvider)
            .scores(_qualityInfoMap);
        _scoreMap
          ..clear()
          ..addAll(scores);
        _queueProbes(const []);
      }
    }
  }

  void _stopProbes() {
    _probeQueue.clear();
    for (final token in _probeTokens.values) {
      if (!token.isCancelled) token.cancel('Playback takes priority');
    }
    _isOptimizing = false;
  }

  /// Playback takes the network first: cancel in-flight probes the
  /// moment a stream (re)opens and resume measuring the remaining
  /// sources one at a time once it has had time to establish.
  /// Probes used to keep downloading segments through playback
  /// startup, competing with the player for the same CDN
  /// (Jason真机：播放失败).
  void _pauseProbesForPlayback() {
    _probesPaused = true;
    _stopProbes();
    _backgroundProbeTimer?.cancel();
    // 15s, not 8: the CMS startup watchdog needs up to 12s to
    // declare a stall and fall back; probes resuming at 8s
    // competed with that exact startup window.
    _backgroundProbeTimer = Timer(const Duration(seconds: 15), () {
      _probesPaused = false;
      if (mounted) _queueProbes(_availableSources);
    });
  }

  bool _needsPlaybackResolution(VideoDetail video) => video.needsSourceDetail;

  Future<VideoDetail> _getSourceDetail(VideoDetail video) {
    final site = video.cmsSite;
    if (site != null && video.playGroups.isEmpty) {
      return _getCmsDetail(site, video);
    }
    if (video.isHiker) {
      final source = _hikerSources[video.source];
      if (source == null) throw const FormatException('此海阔源已停用或删除');
      return _tvBoxDetails.putIfAbsent(video, () async {
        try {
          final detail = await ref
              .read(hikerServiceProvider)
              .detail(source, video);
          if (detail.lines.isEmpty) {
            throw const FormatException('此小程序没有返回可播放选集');
          }
          _hikerDetails[video] = detail;
          return VideoDetail(
            id: video.id,
            title: video.title,
            poster: video.poster,
            source: video.source,
            sourceName: video.sourceName,
            year: video.year,
            desc: detail.description,
            playGroups: detail.lines,
            isHiker: true,
          );
        } catch (_) {
          _tvBoxDetails.remove(video);
          rethrow;
        }
      });
    }
    if (video.isTvBox || video.isCatPaw) return _getTvBoxDetail(video);
    if (!video.isWebSource || video.playGroups.isNotEmpty) {
      return Future.value(video);
    }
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

  Future<VideoDetail> _getCmsDetail(SiteConfig site, VideoDetail video) async {
    final pending = _tvBoxDetails.putIfAbsent(video, () async {
      final detail = await ref
          .read(cmsServiceProvider)
          .getDetail(site, video.id);
      if (detail == null) {
        throw const FormatException('此站源没有返回可播放的线路');
      }
      return detail;
    });
    try {
      return await pending;
    } catch (_) {
      if (identical(_tvBoxDetails[video], pending)) _tvBoxDetails.remove(video);
      rethrow;
    }
  }

  Future<VideoDetail> _getTvBoxDetail(VideoDetail video) async {
    final station = video.isCatPaw
        ? _catPawSources[video.source]
        : _tvBoxSources[video.source];
    if (station == null) throw const FormatException('此站源已停用或删除');
    final TvBoxService service = video.isCatPaw
        ? ref.read(catPawServiceProvider)
        : ref.read(tvBoxServiceProvider);
    final pending = _tvBoxDetails.putIfAbsent(
      video,
      () => service.detail(station, video),
    );
    try {
      final result = await pending;
      if (result.playGroups.isEmpty) {
        throw const FormatException('此站源没有可用的播放线路');
      }
      // Some rules return a canonical ID that differs from their search ID.
      final detail = result == video
          ? result
          : VideoDetail(
              id: video.id,
              title: result.title,
              poster: result.poster,
              playGroups: result.playGroups,
              source: video.source,
              sourceName: video.sourceName,
              year: result.year ?? video.year,
              desc: result.desc,
              typeName: result.typeName,
              isTvBox: video.isTvBox,
              isCatPaw: video.isCatPaw,
            );
      final index = _availableSources.indexOf(video);
      if (mounted &&
          index >= 0 &&
          !identical(_availableSources[index], detail)) {
        setState(() => _availableSources[index] = detail);
      }
      return detail;
    } catch (_) {
      if (identical(_tvBoxDetails[video], pending)) _tvBoxDetails.remove(video);
      if (video.playGroups.isNotEmpty) return video;
      rethrow;
    }
  }

  Future<TvBoxPlayback> _resolveSource(
    VideoDetail video,
    PlayGroup group,
    int episode,
  ) async {
    if (video.isHiker) {
      final source = _hikerSources[video.source];
      if (source == null) throw const FormatException('此海阔源已停用或删除');
      final target = group.urls[episode];
      return ref
          .read(hikerServiceProvider)
          .playback(
            source,
            target,
            headers: _hikerDetails[video]?.headers[target] ?? const {},
          );
    }
    if (video.isWebSource) {
      final source = _webSources[video.source];
      if (source == null) throw const FormatException('此网页源已停用或删除');
      return ref
          .read(webSourceServiceProvider)
          .playback(source, group.urls[episode]);
    }
    final station = video.isCatPaw
        ? _catPawSources[video.source]
        : _tvBoxSources[video.source];
    if (station == null) throw const FormatException('此站源已停用或删除');
    final TvBoxService service = video.isCatPaw
        ? ref.read(catPawServiceProvider)
        : ref.read(tvBoxServiceProvider);
    return service.resolve(station, group.name, group.urls[episode]);
  }

  void _handlePlayAction(int index, {double? resumePosition}) {
    final group = _selectedLine;
    if (group == null || group.urls.isEmpty) return;
    _pauseProbesForPlayback();
    setState(() {
      final episode = index >= 0 && index < group.urls.length ? index : 0;
      if (group.urls[_currentEpisodeIndex] != group.urls[episode]) {
        _videoSize = null;
      }
      _failedPlaybackUrls.clear();
      if (index != _currentEpisodeIndex || resumePosition != null) {
        _initialResumePosition = resumePosition;
      }
      _currentEpisodeIndex = episode;
      _playbackRevision++;
      _prepareTvBoxPlayback();
    });
  }

  void _boundEpisodeIndex(VideoDetail source) {
    if (_currentEpisodeIndex < 0 ||
        _currentEpisodeIndex >= source.playGroups[_lineIndex].urls.length) {
      _currentEpisodeIndex = 0;
      _initialResumePosition = null;
    }
  }

  Future<bool> _switchSource(
    VideoDetail source, {
    bool automatic = false,
    double? resumePosition,
  }) async {
    final request = automatic ? _sourceRequest : ++_sourceRequest;
    if (!automatic) {
      _autoSelectionTimer?.cancel();
      _autoSelectionTimer = null;
      _tabController.animateTo(0);
      setState(() => _pendingSource = source);
    }
    try {
      final detail = await _getSourceDetail(source);
      if (!mounted || request != _sourceRequest) return false;
      final sample = _samples[source];
      final line =
          sample?.line ??
          detail.playGroups.indexWhere((group) => group.urls.isNotEmpty);
      if (line < 0 ||
          line >= detail.playGroups.length ||
          detail.playGroups[line].urls.isEmpty) {
        throw const FormatException('此站源没有可用的播放线路');
      }
      final group = detail.playGroups[line];
      final episode =
          _currentEpisodeIndex >= 0 && _currentEpisodeIndex < group.urls.length
          ? _currentEpisodeIndex
          : 0;
      var playback = automatic && sample?.episode == episode
          ? sample?.playback
          : null;
      if (automatic && _needsPlaybackResolution(detail) && playback == null) {
        playback = await _resolveSource(detail, group, episode);
        if (!mounted || request != _sourceRequest) return false;
      }
      setState(() {
        if (_selectedLine?.urls[_currentEpisodeIndex] != group.urls[episode]) {
          _videoSize = null;
        }
        _failedPlaybackUrls.clear();
        _currentSource = detail;
        // Keep probing other sources in the background so the
        // source list shows real speeds and stays sorted fastest
        // first; cancelling here left everything 「待测速」.
        _lineIndex = line;
        _boundEpisodeIndex(detail);
        // Source switch from the episode sheet keeps the episode and
        // resumes at the same position in the new source.
        if (resumePosition != null && _currentEpisodeIndex == episode) {
          _initialResumePosition = resumePosition;
        }
        _prepareTvBoxPlayback(sample: playback);
      });
      if (!_needsPlaybackResolution(detail) && identical(detail, source)) {
        unawaited(_fetchFullDetail(detail));
      }
      // Manual source switch: focus returns to the big play button
      // (the source card it was on is excluded once the tab flips
      // back to episodes). Fullscreen sheet switches keep focus
      // inside fullscreen.
      if (!automatic && _isTv && !_tvFullscreen) {
        _focusTvPlayButton();
      }
      _pauseProbesForPlayback();
      _loadSkipConfig();
      return true;
    } catch (error) {
      if (mounted && request == _sourceRequest && !automatic) {
        _showSourceError(error);
      }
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
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _prepareTvBoxPlayback({TvBoxPlayback? sample}) {
    _tvBoxPlayback = null;
    final source = _currentSource;
    final group = _selectedLine;
    if (source == null || !_needsPlaybackResolution(source) || group == null) {
      return;
    }
    final playback = sample == null
        ? _resolveSource(source, group, _currentEpisodeIndex)
        : Future.value(sample);
    unawaited(
      playback.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
    _tvBoxPlayback = playback;
  }

  /// Retry with a fresh playback address. CMS episode URLs are
  /// often signed/time-limited: reusing the URL fetched when the
  /// page opened (probes/auto-select) can time out even though the
  /// source is fine, so refetch the detail and swap in fresh URLs
  /// for the same line/episode. Resolution sources (TVBox/猫爪/
  /// 海阔/网页） re-resolve via _handlePlayAction. Shared by the
  /// player retry button and the mobile play button; TV/Windows
  /// get the same fresher retry, layout untouched.
  Future<void> _refreshPlayback() async {
    final source = _currentSource;
    final group = _selectedLine;
    if (source == null || group == null) return;
    final episode = _currentEpisodeIndex;
    final resume = _playerKey.currentState?.position.inSeconds.toDouble();
    final resumePosition = resume != null && resume > 0 ? resume : null;
    if (_needsPlaybackResolution(source)) {
      _handlePlayAction(episode, resumePosition: resumePosition);
      return;
    }
    final site = source.cmsSite;
    if (site != null) {
      try {
        final fresh = await ref
            .read(cmsServiceProvider)
            .getDetail(site, source.id);
        if (!mounted || _currentSource != source) return;
        if (fresh != null && fresh.playGroups.isNotEmpty) {
          var line = fresh.playGroups.indexWhere(
            (candidate) =>
                candidate.name == group.name && candidate.urls.isNotEmpty,
          );
          if (line < 0) {
            line = fresh.playGroups.indexWhere(
              (candidate) => candidate.urls.isNotEmpty,
            );
          }
          if (line >= 0) {
            final freshGroup = fresh.playGroups[line];
            var freshEpisode = episode;
            if (episode < group.titles.length) {
              final byTitle = freshGroup.titles.indexOf(group.titles[episode]);
              if (byTitle >= 0) freshEpisode = byTitle;
            }
            if (freshEpisode >= freshGroup.urls.length) freshEpisode = 0;
            setState(() {
              _currentSource = fresh;
              _lineIndex = line;
              _currentEpisodeIndex = freshEpisode;
              _failedPlaybackUrls.clear();
              final index = _availableSources.indexOf(source);
              if (index >= 0) _availableSources[index] = fresh;
            });
            _handlePlayAction(freshEpisode, resumePosition: resumePosition);
            return;
          }
        }
      } catch (_) {
        // Fall through to a plain re-open of the current URL.
      }
    }
    if (mounted && _currentSource == source) {
      _handlePlayAction(episode, resumePosition: resumePosition);
    }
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
      final site =
          partial.cmsSite ??
          (await ref.read(configServiceProvider).getSites()).firstWhere(
            (site) => site.key == partial.source,
          );

      final fullDetail = await cmsService.getDetail(site, partial.id);
      if (fullDetail != null &&
          fullDetail.playGroups.isNotEmpty &&
          fullDetail.playGroups.first.urls.isNotEmpty &&
          mounted &&
          identical(_currentSource, partial)) {
        final active = _selectedLine!;
        final episode = _currentEpisodeIndex;
        final url = active.urls[episode];
        final selectedIndex = fullDetail.playGroups.indexWhere(
          (group) =>
              group.name == active.name &&
              group.urls.length > episode &&
              group.urls[episode] == url,
        );
        if (selectedIndex < 0) return;
        setState(() {
          _lineIndex = selectedIndex;
          _currentSource = fullDetail;
          _boundEpisodeIndex(fullDetail);
          // 同步更新缓存列表
          final idx = _availableSources.indexOf(partial);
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

  bool _tryNextCmsLine(VideoDetail source, PlayGroup failed, int episode) {
    if (_currentSource != source ||
        _pendingSource != null ||
        _currentEpisodeIndex != episode ||
        _selectedLine?.name != failed.name ||
        _selectedLine?.urls[episode] != failed.urls[episode]) {
      return false;
    }
    _failedPlaybackUrls.add(failed.urls[episode]);
    if (_failedPlaybackUrls.length >= 2) return false;

    String label(String value) => _normalizeTitle(value).replaceAllMapped(
      RegExp(r'\d+'),
      (match) => int.tryParse(match.group(0)!)?.toString() ?? match.group(0)!,
    );
    final title = label(failed.titles[episode]);
    for (final (index, line) in _currentSource!.playGroups.indexed) {
      if (index == _lineIndex) continue;
      final next = failed.urls.length == 1 && line.urls.length == 1
          ? 0
          : line.titles.indexWhere((value) => label(value) == title);
      if (next < 0 ||
          next >= line.urls.length ||
          _failedPlaybackUrls.contains(line.urls[next])) {
        continue;
      }
      if (CmsService.isCmsShare(line.name, line.urls[next])) continue;
      final uri = Uri.tryParse(line.urls[next]);
      if (uri == null ||
          !const {'http', 'https'}.contains(uri.scheme) ||
          uri.host.isEmpty) {
        continue;
      }
      setState(() {
        _videoSize = null;
        _lineIndex = index;
        _currentEpisodeIndex = next;
      });
      return true;
    }
    return false;
  }

  Future<void> _savePlayRecord(
    Duration position,
    Duration duration, {
    bool isFinal = false,
  }) async {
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
      totalTime: duration.inSeconds > 0
          ? duration.inSeconds
          : (_initialResumePosition?.toInt() ?? 0),
      saveTime: DateTime.now().millisecondsSinceEpoch,
      searchTitle: widget.subject.title,
      doubanId: _doubanId,
    );
    try {
      await Future.microtask(() => _historyNotifier.saveRecord(record));
    } catch (e) {
      debugPrint('保存历史记录失败: $e');
    }
  }

  @override
  void dispose() {
    _stopProbes();
    _autoSelectionTimer?.cancel();
    _backgroundProbeTimer?.cancel();
    _probeUiTimer?.cancel();
    _tvFullscreenRetryTimer?.cancel();
    _mobileScrollController.dispose();
    _tvPlayFocus.dispose();
    _collapseFocus.dispose();
    _backFocus.dispose();
    _tvDescBtnFocus.dispose();
    _tvSourcesBtnFocus.dispose();
    _tvFavoriteFocus.dispose();
    _tvAutoplayFocus.dispose();
    _tvSortFocus.dispose();
    _tvDescFocus.dispose();
    for (final node in _tvCastFocus.values) {
      node.dispose();
    }
    for (final node in _tvLineFocus.values) {
      node.dispose();
    }
    for (final node in _tvVersionFocus.values) {
      node.dispose();
    }
    WidgetsBinding.instance.removeObserver(this);
    _tabController.dispose();
    for (final node in _panelTabFocus) {
      node.dispose();
    }
    for (final node in _episodeFocus.values) {
      node.dispose();
    }
    for (final node in _sourceFocus.values) {
      node.dispose();
    }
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
    if (!_hasSelectedResults) {
      ref.listen(tvBoxSourcesProvider, (previous, next) {
        if (previous?.hasValue == true &&
            next is AsyncData<List<TvBoxSource>>) {
          unawaited(_addNewStations(next.value));
        }
      });
      ref.listen(catPawSourcesProvider, (previous, next) {
        if (previous?.hasValue == true &&
            next is AsyncData<List<CatPawSource>>) {
          unawaited(_addNewStations(next.value, catPaw: true));
        }
      });
    }
    // Favorite state follows the unified store (home row removal
    // while this page is open reflects here too).
    final favorites = ref.watch(favoritesProvider).value;
    if (favorites != null) {
      _isFavorite = favorites.any(
        (f) => f.identity == _detailFavorite().identity,
      );
    }
    final theme = Theme.of(context);
    final viewport = MediaQuery.sizeOf(context);
    final isIOS = theme.platform == TargetPlatform.iOS;
    final tabletLandscape =
        viewport.shortestSide >= 600 && viewport.width > viewport.height;
    final horizontalPadding = isIOS
        ? (viewport.shortestSide < 600 ? 16.0 : 24.0)
        : (viewport.width > 960 ? 48.0 : 24.0);

    if (isTvMode(context, ref.watch(androidTvProvider).value ?? false)) {
      return TvFocusTraversalGroup(
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: _handleTvDetailKey,
          child: Scaffold(body: _buildTvDetailPage(theme, viewport)),
        ),
      );
    }
    // Phone/tablet (iOS + Android non-TV): poster-first mobile
    // layout. TV returned above; Windows/desktop keep the layout
    // below untouched.
    if (_isMobileDetail) {
      return _buildMobileDetailPage(theme, viewport);
    }
    return TvFocusTraversalGroup(
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: _handleTvDetailKey,
        child: ZenScaffold(
          body: Stack(
            children: [
              // Full-screen sigma-24 blur is the most expensive
              // layer on this page (Windows ANGLE especially);
              // isolate it so spinner/probe rebuilds never repaint
              // or recomposite it.
              Positioned.fill(
                child: RepaintBoundary(
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: 0.1,
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                        child: CoverImage(imageUrl: widget.subject.cover),
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                top: false,
                bottom: false,
                child: CustomScrollView(
                  slivers: [
                    SliverAppBar(
                      backgroundColor: Colors.transparent,
                      floating: true,
                      pinned: isIOS,
                      leading: IconButton(
                        focusNode: _backFocus,
                        icon: const Icon(LucideIcons.chevronLeft, size: 24),
                        onPressed: _leaveDetails,
                      ),
                      title: Text(
                        widget.subject.title,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      // Windows/desktop detail had no favorite
                      // entry before 1.1.63 (TV/mobile did); the
                      // app-bar heart keeps the frozen desktop
                      // layout otherwise untouched.
                      actions: [FavoriteButton(favorite: _detailFavorite())],
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: horizontalPadding,
                          vertical: 8,
                        ),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final isTv = isTvMode(
                              context,
                              ref.watch(androidTvProvider).value ?? false,
                            );
                            // 960-wide TV viewports sit exactly on the old
                            // breakpoint; TV gets side-by-side from 800 up.
                            final sideBySide = isIOS
                                ? tabletLandscape && constraints.maxWidth >= 710
                                : viewport.width > 960 ||
                                      (isTv && constraints.maxWidth >= 800);
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildPlayerAndEpisodeSection(
                                  theme,
                                  sideBySide,
                                  viewport,
                                  constraints.maxWidth,
                                ),
                                const SizedBox(height: 24),
                                _buildDetailSection(theme, sideBySide),
                                const SizedBox(height: 80),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool get _isTv =>
      isTvMode(context, ref.read(androidTvProvider).value ?? false);

  /// TV-only: match this title on TMDB for backdrop art plus the
  /// 演职人员 row. Any miss/failure leaves the poster backdrop
  /// and an empty cast row, silently.
  Future<void> _loadTmdbBackdrop() async {
    try {
      final settings = await ref.read(configServiceProvider).getTmdbSettings();
      if (!mounted || !settings.isUsable) return;
      final episodeHint =
          [
            if (widget.preferredSource != null) widget.preferredSource!,
            ...widget.searchResults,
          ].fold<int>(
            0,
            (max, source) => source.playGroups.fold<int>(
              max,
              (m, group) => group.urls.length > m ? group.urls.length : m,
            ),
          );
      final details = await ref
          .read(tmdbServiceProvider)
          .findDetails(
            settings: settings,
            title: widget.subject.title,
            year: widget.subject.year,
            isTvHint: episodeHint > 1,
          );
      if (mounted && details != null) {
        setState(() {
          _tmdbDetails = details;
          if (details.backdropUrl != null) {
            _tmdbBackdropUrl = details.backdropUrl;
          }
        });
      }
    } catch (_) {}
  }

  /// Park remote focus on the TV big play button (next frame, once
  /// the button is in the tree and this page is the current route).
  void _focusTvPlayButton() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isTv || _tvFullscreen) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      if (_tvPlayFocus.context != null) _tvPlayFocus.requestFocus();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _requestTvPlayFocusNow() {
    if (_tvPlayFocus.context != null) {
      _tvPlayFocus.requestFocus();
    } else {
      _focusTvPlayButton();
    }
  }

  /// First TV build claims initial focus for the play button, even
  /// if native TV detection resolved after the first frame or the
  /// user already pressed a direction key while searching.
  void _claimTvPlayInitialFocus() {
    if (_tvPlayInitialClaimed) return;
    _tvPlayInitialClaimed = true;
    _focusTvPlayButton();
  }

  /// Enter fullscreen for the current episode from the big button or
  /// the media/menu key, wherever focus currently sits. While the
  /// source/player is still loading, retry briefly so one press
  /// during search still lands in fullscreen once ready.
  void _enterTvFullscreen() {
    if (!_isTv || _tvFullscreen) return;
    _tvFullscreenRetryTimer?.cancel();
    if (_playerKey.currentState?.enterFullscreen() == true) return;
    var attempts = 0;
    _tvFullscreenRetryTimer = Timer.periodic(
      const Duration(milliseconds: 400),
      (timer) {
        attempts++;
        if (!mounted ||
            _tvFullscreen ||
            ModalRoute.of(context)?.isCurrent != true ||
            attempts > 15) {
          timer.cancel();
          return;
        }
        if (_playerKey.currentState?.enterFullscreen() == true) {
          timer.cancel();
        }
      },
    );
  }

  /// Page-level TV keys: media play / menu key anywhere on the
  /// detail page (panel, tabs, collapse button) enters fullscreen.
  /// Focus inside the preview player is handled earlier by the
  /// controls via onTvMediaPlayKey; fullscreen never reaches here
  /// because its route is on top.
  KeyEventResult _handleTvDetailKey(FocusNode node, KeyEvent event) {
    if (!_isTv || _tvFullscreen) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.contextMenu) {
      if (event is KeyDownEvent) _enterTvFullscreen();
      return KeyEventResult.handled;
    }
    // Batch B zone navigation (back / actions / episodes / sources
    // / description). Explicit routing replaces the geometric
    // panel-era paths; see video_detail_tv.dart.
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      if (_handleTvZoneKey(key)) return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _leaveDetails() {
    final route = ModalRoute.of(context);
    if (route?.isCurrent != true) return;
    final navigator = route!.navigator;
    if (navigator?.canPop() != true) return;
    _playerKey.currentState?.pauseForNavigation();
    navigator!.pop();
  }

  Widget _buildPlayerAndEpisodeSection(
    ThemeData theme,
    bool isPC,
    Size viewport,
    double availableWidth,
  ) {
    final isIOS = theme.platform == TargetPlatform.iOS;
    if (!isPC) {
      final panelHeight = isIOS
          ? (viewport.height * .4).clamp(220.0, 340.0)
          : 360.0;
      return Column(
        children: [
          _buildVideoPlayer(theme),
          const SizedBox(height: 20),
          _buildEpisodePanel(theme, panelHeight),
        ],
      );
    }
    // Non-TV only (batch B): TV builds _buildTvDetailPage instead.
    final panelWidth = isIOS
        ? (availableWidth * .34).clamp(252.0, 360.0)
        : (viewport.width > 1400 ? 400.0 : 360.0);
    final playerWidth =
        availableWidth - 24 - (_isEpisodeSelectorCollapsed ? 0 : panelWidth);
    final playerHeight = isIOS
        ? math.min(playerWidth * 9 / 16, viewport.height * .7)
        : _calculatePlayerHeight(viewport.width);
    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _buildVideoPlayer(theme, wideHeight: playerHeight)),
            const SizedBox(width: 24),
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: _isEpisodeSelectorCollapsed ? 0 : panelWidth,
              child: _isEpisodeSelectorCollapsed
                  ? const SizedBox()
                  : _buildEpisodePanel(theme, playerHeight),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Spacer(),
            RemoteAction(
              focusNode: _collapseFocus,
              onActivate: () => setState(
                () =>
                    _isEpisodeSelectorCollapsed = !_isEpisodeSelectorCollapsed,
              ),
              child: GestureDetector(
                onTap: () => setState(
                  () => _isEpisodeSelectorCollapsed =
                      !_isEpisodeSelectorCollapsed,
                ),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: theme.dividerColor),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _isEpisodeSelectorCollapsed
                              ? LucideIcons.maximize2
                              : LucideIcons.minimize2,
                          size: 14,
                          color: theme.colorScheme.secondary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _isEpisodeSelectorCollapsed ? '展开选集' : '收起选集',
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.secondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// TV-only explicit fullscreen entry (batch A). Large type/target
  /// for elderly users, label carries the current episode, and it
  /// owns initial focus so one confirm press goes fullscreen.
  Widget _buildTvPlayButton(ThemeData theme) {
    _claimTvPlayInitialFocus();
    final group = _selectedLine;
    // Source became ready after search/probing: reclaim focus to
    // the play button even if direction keys during loading had
    // drifted it into the panel (the old player claim never did).
    if (group != null && !_tvPlayReadyClaimed) {
      _tvPlayReadyClaimed = true;
      _focusTvPlayButton();
    }
    final label = group == null || group.urls.length <= 1
        ? '全屏播放'
        : '播放 第${_currentEpisodeIndex + 1}集';
    return Align(
      alignment: Alignment.centerLeft,
      child: RemoteAction(
        key: const ValueKey('tv-detail-play-button'),
        focusNode: _tvPlayFocus,
        autofocus: true,
        onActivate: _enterTvFullscreen,
        child: GestureDetector(
          onTap: _enterTvFullscreen,
          child: Container(
            height: 60,
            padding: const EdgeInsets.symmetric(horizontal: 28),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  LucideIcons.play,
                  size: 26,
                  color: theme.colorScheme.onPrimary,
                ),
                const SizedBox(width: 10),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.onPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  double _calculatePlayerHeight(double screenWidth) {
    if (screenWidth < 1200) return 400;
    if (screenWidth < 1600) return 520;
    return 640;
  }

  Widget _buildVideoPlayer(
    ThemeData theme, {
    double? wideHeight,
    bool tvPreview = false,
  }) {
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
                if (_isSearching ||
                    _pendingSource != null ||
                    _isOptimizing) ...[
                  const CircularProgressIndicator(color: Colors.white),
                  const SizedBox(height: 16),
                ],
                Text(
                  _pendingSource != null || _autoSelecting
                      ? '正在加载资源...'
                      : _isOptimizing
                      ? '正在测速，选择最快播放源…'
                      : _loadingMessage,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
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
        if (_currentSource == source &&
            _selectedLine?.name == group.name &&
            _currentEpisodeIndex == episode &&
            _tvBoxPlayback == resolution &&
            _selectedLine?.urls[episode] == group.urls[episode]) {
          _playNextEpisode();
        }
      }

      Widget player(
        String url,
        Map<String, String> headers, {
        bool resolving = false,
        String? error,
      }) => EchoVideoPlayer(
        key: _playerKey,
        playbackRevision: Object.hash(resolution, _playbackRevision),
        isResolving: resolving,
        resolveError: error,
        url: url,
        httpHeaders: headers,
        isCms: !_needsPlaybackResolution(source),
        probeTvBoxMedia: _needsPlaybackResolution(source),
        onVideoSizeChanged: (size) {
          if (_videoSize != size) setState(() => _videoSize = size);
        },
        onStartupFailure:
            !_needsPlaybackResolution(source) && source.playGroups.length > 1
            ? () => _tryNextCmsLine(source, group, episode)
            : null,
        onRetry: () => unawaited(_refreshPlayback()),
        resolvePlaybackFallback: source.isTvBox || source.isCatPaw
            ? (url) async {
                final station = source.isCatPaw
                    ? _catPawSources[source.source]
                    : _tvBoxSources[source.source];
                if (station == null) return null;
                final TvBoxService service = source.isCatPaw
                    ? ref.read(catPawServiceProvider)
                    : ref.read(tvBoxServiceProvider);
                return service.resolveAlternative(
                  station,
                  group.name,
                  group.urls[episode],
                  url,
                );
              }
            : source.isHiker
            ? (url) async {
                final program = _hikerSources[source.source];
                if (program == null) return null;
                final target = group.urls[episode];
                try {
                  return await ref
                      .read(hikerServiceProvider)
                      .playback(
                        program,
                        target,
                        headers:
                            _hikerDetails[source]?.headers[target] ?? const {},
                        exclude: url,
                      );
                } on FormatException {
                  return null;
                }
              }
            : null,
        title: '${widget.subject.title} - ${group.titles[episode]}',
        // TV batch A: media/menu key inside the preview enters
        // fullscreen; leaving fullscreen parks focus back on the
        // big play button. Non-TV never triggers either path
        // (controls gate on isTvMode, focus helper gates too).
        onTvMediaPlayKey: _enterTvFullscreen,
        tvPreview: tvPreview,
        onFullscreenChanged: (fullscreen) {
          _tvFullscreen = fullscreen;
          if (!fullscreen) _focusTvPlayButton();
        },
        initialPosition: _initialResumePosition,
        skipConfig: _skipConfig,
        onSkipConfigChange: (newConfig) async {
          await ref
              .read(configServiceProvider)
              .saveSkipConfig('${source.source}-${source.id}', newConfig);
          if (mounted && _currentSource == source) {
            setState(() => _skipConfig = newConfig);
          }
        },
        hasNextEpisode: hasNext,
        onNextEpisode: hasNext ? next : null,
        episodeTitles: group.titles,
        episodeIndex: episode,
        sourceOptions: [
          for (final option in _availableSources)
            PlaybackSourceOption(
              label: option.sourceName,
              selected:
                  option == source ||
                  (option.sourceName == source.sourceName &&
                      option.id == source.id),
            ),
        ],
        onSourceSelected: (index) {
          if (index < 0 || index >= _availableSources.length) return;
          final target = _availableSources[index];
          if (target == _currentSource) return;
          final resume = _playerKey.currentState?.position.inSeconds.toDouble();
          unawaited(_switchSource(target, resumePosition: resume));
        },
        onEpisodeSelected: (index) {
          if (_currentSource == source &&
              _selectedLine?.name == group.name &&
              _currentEpisodeIndex == episode &&
              _tvBoxPlayback == resolution) {
            _handlePlayAction(index);
          }
        },
        onProgress: (pos, dur, {isFinal = false}) {
          if (_currentSource == source &&
              _selectedLine?.name == group.name &&
              _currentEpisodeIndex == episode) {
            _savePlayRecord(pos, dur, isFinal: isFinal);
          }
        },
        onEnded: _autoPlayNext && hasNext
            ? () {
                if (_autoPlayNext) next();
              }
            : null,
      );
      content = _needsPlaybackResolution(source)
          ? FutureBuilder<TvBoxPlayback>(
              future: resolution,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return player(
                    snapshot.data?.url.toString() ?? group.urls[episode],
                    snapshot.data?.headers ?? const {},
                    resolving: true,
                  );
                }
                if (snapshot.data case final playback?) {
                  return player(playback.url.toString(), playback.headers);
                }
                final error = snapshot.error;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    player(
                      group.urls[episode],
                      const {},
                      error: error is FormatException
                          ? error.message
                          : '无法解析播放地址',
                    ),
                    if (error is TvBoxWebPlayback)
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: TextButton(
                          onPressed: () =>
                              openTvBoxPlaybackPage(context, error.url),
                          child: const Text('打开播放网页'),
                        ),
                      ),
                  ],
                );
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
            child: const Chip(label: Text('正在加载资源...')),
          ),
        ],
      );
    }

    final viewport = MediaQuery.sizeOf(context);
    final size = _videoSize;
    final portraitRatio = size != null && size.height > size.width
        ? size.width / size.height
        : null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final compactHeight = theme.platform == TargetPlatform.iOS
            ? math.min(width * 9 / 16, viewport.height * .68)
            : width * 9 / 16;
        final landscapeHeight = wideHeight ?? compactHeight;
        final height = portraitRatio == null
            ? landscapeHeight
            : math.min(
                width / portraitRatio,
                wideHeight ?? math.max(landscapeHeight, viewport.height * .68),
              );
        return Align(
          alignment: Alignment.topCenter,
          child: RepaintBoundary(
            child: Container(
              width: portraitRatio == null ? width : height * portraitRatio,
              height: height,
              decoration: BoxDecoration(
                color: Colors.black,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.3),
                    blurRadius: 40,
                    offset: const Offset(0, 20),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: content,
            ),
          ),
        );
      },
    );
  }

  /// D-pad handling inside the episode/source panel. Tab left/right
  /// switches tabs; tab down enters the current tab's content (first
  /// episode / first source) instead of escaping to the collapse
  /// button below the panel; up from the top row of the content
  /// returns to the tab. Everything else uses geometric traversal.
  KeyEventResult _handlePanelKey(FocusNode node, KeyEvent event) {
    // D-pad panel navigation is TV-only. Windows/iOS/phone keep the
    // original behaviour: tap/swipe to switch tabs (TabBarView), and
    // keyboard arrows use default focus traversal.
    if (!isTvMode(context, ref.read(androidTvProvider).value ?? false)) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final primary = FocusManager.instance.primaryFocus;
    final tabIndex = primary == null ? -1 : _panelTabFocus.indexOf(primary);
    if (tabIndex >= 0) {
      // Left from the first tab used to be swallowed; it now returns
      // to the big play button (batch A home position).
      if (key == LogicalKeyboardKey.arrowLeft && tabIndex == 0) {
        _requestTvPlayFocusNow();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight) {
        final next =
            (tabIndex + (key == LogicalKeyboardKey.arrowRight ? 1 : -1)).clamp(
              0,
              1,
            );
        if (next != tabIndex) {
          _tabController.animateTo(next);
          _panelTabFocus[next].requestFocus();
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        final target = _firstPanelContentFocus(tabIndex);
        if (target != null) {
          target.requestFocus();
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    }
    // Left from a source card used to be a coin flip between the
    // tab and the player; left from the leftmost episode chip was
    // similarly unpredictable. Both now return to the play button.
    if (key == LogicalKeyboardKey.arrowLeft && primary != null) {
      if (_sourceFocus.values.contains(primary)) {
        _requestTvPlayFocusNow();
        return KeyEventResult.handled;
      }
      if (_episodeFocus.values.contains(primary)) {
        final hasLeftNeighbour = _episodeFocus.values.any(
          (n) =>
              n != primary &&
              n.context != null &&
              n.rect.right <= primary.rect.left + 1 &&
              n.rect.top < primary.rect.bottom &&
              n.rect.bottom > primary.rect.top,
        );
        if (!hasLeftNeighbour) {
          _requestTvPlayFocusNow();
          return KeyEventResult.handled;
        }
      }
    }
    if (key == LogicalKeyboardKey.arrowUp && primary != null) {
      // Up from the first source card returns to the tab, skipping the
      // re-probe button that sits above the list.
      final sourceNodes =
          _sourceFocus.values
              .where((n) => n.context != null && n.canRequestFocus)
              .toList()
            ..sort((a, b) => a.rect.top.compareTo(b.rect.top));
      if (sourceNodes.isNotEmpty && primary == sourceNodes.first) {
        _panelTabFocus[_tabController.index].requestFocus();
        return KeyEventResult.handled;
      }
      // Up from the top row of the episode grid returns to the tab
      // (through the autoplay/sort row when traversal finds it first
      // is fine; only intercept when nothing in the panel is above).
      if (_episodeFocus.values.contains(primary)) {
        final above = _episodeFocus.values.any(
          (n) =>
              n != primary &&
              n.context != null &&
              n.rect.center.dy < primary.rect.top,
        );
        if (!above) {
          final target = GeometricDirectionalTraversalPolicy.geometricTarget(
            node.nearestScope?.traversalDescendants ?? const [],
            primary.rect,
            TraversalDirection.up,
          );
          if (target == null || _panelTabFocus.contains(target)) {
            _panelTabFocus[_tabController.index].requestFocus();
            return KeyEventResult.handled;
          }
        }
      }
    }
    return KeyEventResult.ignored;
  }

  FocusNode? _firstPanelContentFocus(int tabIndex) {
    if (tabIndex == 0) {
      final current = _episodeFocus[_currentEpisodeIndex];
      if (current != null && current.context != null) return current;
      final nodes =
          _episodeFocus.values
              .where((n) => n.context != null && n.canRequestFocus)
              .toList()
            ..sort((a, b) {
              final byTop = a.rect.top.compareTo(b.rect.top);
              return byTop != 0 ? byTop : a.rect.left.compareTo(b.rect.left);
            });
      return nodes.firstOrNull;
    }
    final nodes =
        _sourceFocus.values
            .where((n) => n.context != null && n.canRequestFocus)
            .toList()
          ..sort((a, b) => a.rect.top.compareTo(b.rect.top));
    return nodes.firstOrNull;
  }

  Widget _buildPanelTab(ThemeData theme, int index, String label) {
    final selected = _tabController.index == index;
    return Expanded(
      child: RemoteAction(
        focusNode: _panelTabFocus[index],
        onActivate: () => _tabController.animateTo(index),
        child: GestureDetector(
          onTap: () => _tabController.animateTo(index),
          behavior: HitTestBehavior.opaque,
          child: Container(
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: selected
                      ? theme.colorScheme.primary
                      : theme.dividerColor,
                  width: selected ? 2 : 1,
                ),
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                color: selected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.secondary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEpisodePanel(ThemeData theme, double height) {
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _handlePanelKey,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: theme.dividerColor),
        ),
        child: Column(
          children: [
            Row(
              children: [
                _buildPanelTab(theme, 0, '选集'),
                _buildPanelTab(theme, 1, '源站'),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  // The hidden tab must not take remote focus.
                  ExcludeFocus(
                    excluding: _tabController.index != 0,
                    child: _buildEpisodeTab(theme),
                  ),
                  ExcludeFocus(
                    excluding: _tabController.index != 1,
                    child: _buildSourceTab(theme),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailSection(ThemeData theme, bool isPC) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isPC) ...[
          SizedBox(
            width: 200,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: AspectRatio(
                aspectRatio: 2 / 3,
                child: CoverImage(imageUrl: widget.subject.cover),
              ),
            ),
          ),
          const SizedBox(width: 48),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.subject.title,
                      style: theme.textTheme.displayMedium?.copyWith(
                        fontWeight: FontWeight.w900,
                        fontSize: isPC ? 32 : 24,
                      ),
                    ),
                  ),
                  if ((_fullSubject?.rate ?? widget.subject.rate).isNotEmpty &&
                      (_fullSubject?.rate ?? widget.subject.rate) != '0.0')
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.amber.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '⭐ ${_fullSubject?.rate ?? widget.subject.rate}',
                        style: const TextStyle(
                          color: Colors.amber,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (widget.subject.year != null &&
                      widget.subject.year!.isNotEmpty)
                    _buildInfoBadge(widget.subject.year!, theme),
                  if (_currentSource != null)
                    _buildInfoBadge('${_selectedLine!.urls.length} 集', theme)
                  else if (_isSearching)
                    Container(
                      width: 60,
                      height: 24,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.05,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 24),
              _buildDescriptionSection(theme),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDescriptionSection(ThemeData theme) {
    final description =
        _fullSubject?.description ??
        _currentSource?.desc ??
        widget.subject.description;

    if (description != null && description.isNotEmpty) {
      return Text(
        description,
        style: theme.textTheme.bodyLarge?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.85),
          height: 1.8,
          fontSize: 15,
        ),
      );
    }

    if (!_isDetailLoading) {
      return Text(
        '暂无详情介绍',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildInfoBadge(String text, ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.onSurface.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          color: theme.colorScheme.secondary,
        ),
      ),
    );
  }

  Widget _buildEpisodeTab(ThemeData theme, {bool compact = false}) {
    if (_isSearching && _availableSources.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(strokeWidth: 2),
            const SizedBox(height: 20),
            Text(
              '正在全网搜索播放源...',
              style: TextStyle(
                color: theme.colorScheme.secondary,
                fontSize: 13,
              ),
            ),
          ],
        ),
      );
    }

    // 如果仍在搜索但已经有部分结果，或者搜索已结束但没结果
    if (_currentSource == null) {
      if (_isSearching ||
          _isOptimizing ||
          _autoSelecting ||
          _pendingSource != null) {
        return const Center(child: CircularProgressIndicator(strokeWidth: 2));
      }
      return Center(child: Text(_noSitesConfigured ? '未配置有效视频源' : '暂无资源'));
    }

    final source = _currentSource!;
    final group = _selectedLine!;
    final versions =
        VideoResultGrouping.bySource(
          _availableSources,
        )[VideoResultGrouping.sourceKey(source)] ??
        const <VideoDetail>[];

    return ListView(
      key: const PageStorageKey('episode-selector'),
      children: [
        if (versions.length > 1)
          Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? 10 : 16,
              10,
              compact ? 10 : 16,
              0,
            ),
            child: _buildVersionPicker(theme, source, versions),
          ),
        if (source.playGroups.length > 1)
          Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? 10 : 16,
              10,
              compact ? 10 : 16,
              0,
            ),
            child: PlaybackLinePicker(
              lines: source.playGroups,
              selected: _lineIndex,
              onSelected: (index) => setState(() {
                _failedPlaybackUrls.clear();
                final previousUrl = _selectedLine!.urls[_currentEpisodeIndex];
                _lineIndex = index;
                _boundEpisodeIndex(source);
                if (_selectedLine?.urls[_currentEpisodeIndex] != previousUrl) {
                  _videoSize = null;
                }
                _prepareTvBoxPlayback();
              }),
            ),
          ),
        // 操控栏：自动播放 & 排序
        Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 10 : 16,
            8,
            compact ? 10 : 16,
            0,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // 自动播放开关
              RemoteAction(
                onActivate: () =>
                    setState(() => _autoPlayNext = !_autoPlayNext),
                child: GestureDetector(
                  onTap: () => setState(() => _autoPlayNext = !_autoPlayNext),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: _autoPlayNext
                            ? theme.colorScheme.primary.withValues(alpha: 0.1)
                            : theme.colorScheme.onSurface.withValues(
                                alpha: 0.05,
                              ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _autoPlayNext
                                ? LucideIcons.playCircle
                                : LucideIcons.stopCircle,
                            size: 14,
                            color: _autoPlayNext
                                ? theme.colorScheme.primary
                                : theme.colorScheme.secondary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            compact
                                ? '连播:${_autoPlayNext ? "开" : "关"}'
                                : '自动连播: ${_autoPlayNext ? "开" : "关"}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: _autoPlayNext
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.secondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // 排序切换
              RemoteAction(
                onActivate: () => setState(() => _descending = !_descending),
                child: GestureDetector(
                  onTap: () => setState(() => _descending = !_descending),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Row(
                      children: [
                        Icon(
                          LucideIcons.arrowUpDown,
                          size: 14,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _descending ? '倒序' : '正序',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Divider(
          height: 16,
          indent: compact ? 10 : 16,
          endIndent: compact ? 10 : 16,
        ),
        Padding(
          padding: EdgeInsets.all(compact ? 10 : 16),
          child: Wrap(
            spacing: compact ? 8 : 10,
            runSpacing: compact ? 8 : 10,
            children: List.generate(group.urls.length, (i) {
              final index = _descending ? (group.urls.length - 1 - i) : i;
              final isCurrent = _currentEpisodeIndex == index;
              final title = episodeLabel(group.titles[index], index);

              return RemoteAction(
                focusNode: _episodeNode(index),
                onActivate: () => _handlePlayAction(index),
                child: GestureDetector(
                  onTap: () => _handlePlayAction(index),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 10 : 16,
                        vertical: 8,
                      ),
                      constraints: BoxConstraints(minWidth: compact ? 52 : 60),
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurface.withValues(
                                alpha: 0.05,
                              ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: isCurrent
                              ? (theme.brightness == Brightness.dark
                                    ? Colors.black
                                    : Colors.white)
                              : theme.colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ],
    );
  }

  Widget _buildVersionPicker(
    ThemeData theme,
    VideoDetail selected,
    List<VideoDetail> versions,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final (index, version) in versions.indexed)
          RemoteAction(
            onActivate: () {
              if (version != selected) {
                _switchSource(version);
              }
            },
            child: GestureDetector(
              onTap: () {
                if (version != selected) {
                  _switchSource(version);
                }
              },
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: version == selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurface.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '资源 ${index + 1}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: version == selected
                          ? (theme.brightness == Brightness.dark
                                ? Colors.black
                                : Colors.white)
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildSourceTab(ThemeData theme, {bool compact = false}) {
    if (_availableSources.isEmpty && _isSearching) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_availableSources.isEmpty) {
      return Center(child: Text(_noSitesConfigured ? '未配置有效视频源' : '未搜到资源'));
    }
    String statusText = '资源已就绪，选择即可播放';
    if (_isSearching) {
      statusText = '正在全网搜索源站...';
    } else if (_isOptimizing) {
      statusText = '正在检测线路速度…';
    }
    final currentSource = _currentSource;
    final sourceGroups = VideoResultGrouping.bySource(_availableSources);
    final otherSources = sourceGroups.values
        .where(
          (items) =>
              currentSource == null ||
              VideoResultGrouping.sourceKey(items.first) !=
                  VideoResultGrouping.sourceKey(currentSource),
        )
        .map(
          (items) => items.reduce((a, b) => _compareSpeed(a, b) <= 0 ? a : b),
        )
        .toList();
    otherSources.sort(_compareSpeed);
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 10 : 16,
            8,
            compact ? 10 : 16,
            0,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  statusText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.secondary.withValues(alpha: 0.85),
                  ),
                ),
              ),
              RemoteAction(
                onActivate: () =>
                    _queueProbes(_availableSources, refresh: true),
                child: GestureDetector(
                  onTap: () => _queueProbes(_availableSources, refresh: true),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            LucideIcons.refreshCw,
                            size: 12,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '重新测速',
                            style: TextStyle(
                              fontSize: 11,
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            cacheExtent: 800,
            padding: EdgeInsets.all(compact ? 8 : 12),
            children: [
              if (currentSource != null) ...[
                _buildSourceCard(
                  theme,
                  currentSource,
                  isSelected: true,
                  compact: compact,
                  versionCount: sourceGroups[
                              VideoResultGrouping.sourceKey(currentSource)]
                          ?.length ??
                      1,
                ),
                if (otherSources.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 12,
                      horizontal: 8,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: Divider(color: theme.dividerColor)),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            '优选推荐',
                            style: TextStyle(
                              fontSize: 10,
                              color: theme.colorScheme.secondary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Expanded(child: Divider(color: theme.dividerColor)),
                      ],
                    ),
                  ),
              ],
              ...otherSources.map(
                (res) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _buildSourceCard(
                    theme,
                    res,
                    isSelected: false,
                    compact: compact,
                    versionCount:
                        sourceGroups[VideoResultGrouping.sourceKey(res)]
                                ?.length ??
                            1,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSourceCard(
    ThemeData theme,
    VideoDetail res, {
    required bool isSelected,
    bool compact = false,
    int versionCount = 1,
  }) {
    final quality = _qualityInfoMap[res];
    final score = _scoreMap[res];
    final testing = _probes.contains(res) || _probeQueue.contains(res);
    return RemoteAction(
      focusNode: _sourceNode(res),
      onActivate: () => _switchSource(res),
      child: GestureDetector(
        onTap: () => _switchSource(res),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 14,
            vertical: 12,
          ),
          decoration: BoxDecoration(
            color: isSelected
                ? theme.colorScheme.primary.withValues(alpha: 0.08)
                : theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected
                  ? theme.colorScheme.primary.withValues(alpha: 0.4)
                  : theme.dividerColor.withValues(alpha: 0.5),
              width: isSelected ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            res.sourceName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: isSelected
                                  ? FontWeight.w900
                                  : FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        if (score != null && score >= 90) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.orange.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              '推荐',
                              style: TextStyle(
                                color: Colors.orange,
                                fontSize: 8,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                        if (quality != null && !quality.hasError) ...[
                          const SizedBox(width: 6),
                          _buildQualityBadge(theme, quality.quality),
                        ],
                      ],
                    ),
                  ),
                  if (isSelected)
                    Icon(
                      LucideIcons.checkCircle2,
                      size: 16,
                      color: theme.colorScheme.primary,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              // Wrap so phone-width source column stats wrap instead
              // of overflowing; spacing matches the old Row elsewhere.
              Wrap(
                spacing: compact ? 8 : 16,
                runSpacing: 4,
                children: [
                  Text(
                    versionCount > 1
                        ? '$versionCount 个资源版本'
                        : res.playGroups.isEmpty
                        ? '选择后加载选集'
                        : '${res.playGroups.first.urls.length} 集',
                    style: TextStyle(
                      fontSize: 11,
                      color: theme.colorScheme.secondary.withValues(
                        alpha: 0.85,
                      ),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (quality != null && !quality.hasError) ...[
                    _buildStatItem(
                      LucideIcons.gauge,
                      quality.loadSpeed,
                      theme.brightness == Brightness.dark
                          ? const Color(0xFF69F0AE)
                          : Colors.green,
                    ),
                    _buildStatItem(
                      LucideIcons.activity,
                      '${quality.pingTime}ms',
                      theme.brightness == Brightness.dark
                          ? const Color(0xFFFFCC80)
                          : Colors.orange,
                    ),
                  ] else
                    _buildStatItem(
                      LucideIcons.gauge,
                      testing
                          ? '测速中'
                          : quality?.hasError == true
                          ? '检测失败'
                          : '待测速',
                      theme.brightness == Brightness.dark
                          ? const Color(0xFF69F0AE)
                          : Colors.green,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQualityBadge(ThemeData theme, String quality) {
    final dark = theme.brightness == Brightness.dark;
    Color color = dark ? const Color(0xFF69F0AE) : Colors.green;
    if (quality.contains('4K')) {
      color = dark ? const Color(0xFFCE93D8) : Colors.purple;
    }
    if (quality.contains('SD')) {
      color = dark ? const Color(0xFFFFCC80) : Colors.orange;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        quality,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildStatItem(IconData icon, String text, Color color) {
    final bool isTesting = text == '测速中';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 11,
          color: isTesting
              ? Colors.grey.withValues(alpha: 0.5)
              : color.withValues(alpha: 0.8),
        ),
        const SizedBox(width: 4),
        isTesting
            ? SizedBox(
                width: 30,
                height: 2,
                child: LinearProgressIndicator(
                  backgroundColor: Colors.transparent,
                  color: color.withValues(alpha: 0.3),
                ),
              )
            : Text(
                text,
                style: TextStyle(
                  fontSize: 11,
                  color: color,
                  fontWeight: FontWeight.w600,
                  fontFamily: 'monospace',
                ),
              ),
      ],
    );
  }
}
