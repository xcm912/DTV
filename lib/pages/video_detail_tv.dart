part of 'video_detail.dart';

/// TV-only detail layout (scheme B, batch B). The desktop/phone
/// layout in video_detail.dart is untouched; this file is only
/// built when isTvMode is true. It reuses the page state and the
/// existing play / switch-source / favorite callbacks — no business
/// logic is duplicated here.
///
/// Clean layout: title/meta/actions on the left, big ambient
/// preview on the right (TMDB art until the video starts), source
/// chips above episode chips. Focus model: five explicit zones (back / action
/// row / sources / episodes / description) matching the visual
/// rows. Up/down moves between zones with
/// per-zone memory, left/right moves inside a zone, left at a
/// zone's left edge returns to the big play button, and the media
/// key goes fullscreen from anywhere (batch A). The preview player
/// is an ambient layer: ExcludeFocus, never a focus target.
extension _TvDetailLayout on _VideoDetailPageState {
  // ---- data helpers -------------------------------------------------

  /// Sources shown in the TV source row: current source first, then
  /// the best entry of each other source group (same grouping the
  /// desktop source tab uses, minus the probing noise).
  List<VideoDetail> _tvOrderedSources() {
    final current = _currentSource;
    final groups = VideoResultGrouping.bySource(_availableSources);
    final others =
        groups.values
            .where(
              (items) =>
                  current == null ||
                  VideoResultGrouping.sourceKey(items.first) !=
                      VideoResultGrouping.sourceKey(current),
            )
            .map(
              (items) =>
                  items.reduce((a, b) => _compareSpeed(a, b) <= 0 ? a : b),
            )
            .toList()
          ..sort(_compareSpeed);
    return [?current, ...others];
  }

  List<VideoDetail> _tvVersionsOf(VideoDetail source) =>
      VideoResultGrouping.bySource(
        _availableSources,
      )[VideoResultGrouping.sourceKey(source)] ??
      const <VideoDetail>[];

  List<int> _tvEpisodeOrder() {
    final group = _selectedLine;
    if (group == null) return const [];
    final order = List.generate(group.urls.length, (i) => i);
    return _descending ? order.reversed.toList() : order;
  }

  String get _tvDescription =>
      _fullSubject?.description ??
      _currentSource?.desc ??
      widget.subject.description ??
      '';

  // ---- favorite (unified home favorites store, Jason 1.1.63) ----
  // Aggregated VOD favorites key by title (same as play history
  // and pre-1.1.63 entries), so old favorites keep matching.

  Favorite _detailFavorite() => Favorite(
    title: widget.subject.title,
    sourceName: _currentSource?.sourceName ?? '采集源',
    cover: widget.subject.cover,
    year: widget.subject.year ?? '',
    totalEpisodes: _selectedLine?.urls.length ?? 0,
    saveTime: 0,
    searchTitle: widget.subject.title,
    kind: 'vod',
    payload: {
      if (widget.subject.id.isNotEmpty) 'doubanId': widget.subject.id,
      if ((widget.subject.description ?? '').isNotEmpty)
        'description': widget.subject.description!,
    },
  );

  Future<void> _loadTvFavorite() async {
    try {
      final favorites = await ref.read(configServiceProvider).getFavorites();
      if (!mounted) return;
      final identity = _detailFavorite().identity;
      final found = favorites.any((f) => f.identity == identity);
      if (found != _isFavorite) _refresh(() => _isFavorite = found);
    } catch (_) {}
  }

  Future<void> _toggleTvFavorite() async {
    try {
      final added = await ref
          .read(favoritesProvider.notifier)
          .toggle(_detailFavorite());
      if (!mounted) return;
      _refresh(() => _isFavorite = added);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(added ? '已收藏到首页' : '已取消收藏'),
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (_) {}
  }

  // ---- focus zones --------------------------------------------------

  /// Zone rows in visual order. Autoplay/sort chips prefix the
  /// episode row and line/version chips prefix the source row, so
  /// every control from the old panel stays reachable without
  /// adding extra zones.
  List<List<FocusNode>> _tvZones() {
    final group = _selectedLine;
    final source = _currentSource;
    return [
      [_backFocus],
      // One action row like the reference layout: play first
      // (initial focus), then 演职人员 / 收藏 / 换源.
      [_tvPlayFocus, _tvDescBtnFocus, _tvFavoriteFocus, _tvSourcesBtnFocus],
      [
        if (source != null && source.playGroups.length > 1)
          for (var i = 0; i < source.playGroups.length; i++) _tvLineNode(i),
        if (source != null && _tvVersionsOf(source).length > 1)
          for (final v in _tvVersionsOf(source)) _tvVersionNode(v),
        for (final s in _tvOrderedSources()) _sourceNode(s),
      ],
      [
        if (group != null) ...[
          _tvAutoplayFocus,
          _tvSortFocus,
          for (final i in _tvEpisodeOrder()) _episodeNode(i),
        ],
      ],
      [
        if ((_tmdbDetails?.cast ?? const []).isEmpty)
          _tvDescFocus
        else
          for (var i = 0; i < _tmdbDetails!.cast.length; i++) _tvCastNode(i),
      ],
    ];
  }

  FocusNode? _tvZoneDefault(int zone, List<FocusNode> nodes) {
    if (nodes.isEmpty) return null;
    final remembered = _tvZoneMemory[zone];
    if (remembered != null && nodes.contains(remembered)) return remembered;
    return switch (zone) {
      1 => _tvPlayFocus,
      3 => _episodeNode(_currentEpisodeIndex),
      2 => _currentSource == null ? nodes.first : _sourceNode(_currentSource!),
      _ => nodes.first,
    };
  }

  void _tvFocusZone(int zone) {
    final zones = _tvZones();
    if (zone < 0 || zone >= zones.length) return;
    final target = _tvZoneDefault(zone, zones[zone]);
    if (target != null && target.context != null) target.requestFocus();
  }

  /// Explicit zone navigation. Returns true when handled.
  bool _handleTvZoneKey(LogicalKeyboardKey key) {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return false;
    final zones = _tvZones();
    var zone = -1;
    var index = -1;
    for (var z = 0; z < zones.length; z++) {
      final i = zones[z].indexOf(primary);
      if (i >= 0) {
        zone = z;
        index = i;
        break;
      }
    }
    if (zone < 0) return false;
    _tvZoneMemory[zone] = primary;

    switch (key) {
      case LogicalKeyboardKey.arrowLeft:
        if (index > 0) {
          zones[zone][index - 1].requestFocus();
        } else if (zone >= 2) {
          // Left edge of a lower zone: straight home to play.
          _requestTvPlayFocusNow();
        }
        return true;
      case LogicalKeyboardKey.arrowRight:
        if (zone == 0) {
          _requestTvPlayFocusNow();
        } else if (index < zones[zone].length - 1) {
          zones[zone][index + 1].requestFocus();
        }
        return true;
      case LogicalKeyboardKey.arrowDown:
        if (zone == 0) {
          _requestTvPlayFocusNow();
          return true;
        }
        // Skip empty zones (e.g. episodes while still searching).
        for (var z = zone + 1; z < zones.length; z++) {
          if (zones[z].isNotEmpty) {
            _tvFocusZone(z);
            return true;
          }
        }
        return true; // bottom zone: stay, never fall through
      case LogicalKeyboardKey.arrowUp:
        if (zone <= 1) {
          if (zone == 1) _backFocus.requestFocus();
          return true;
        }
        // Up walks the visual rows one at a time (description ->
        // episodes -> sources -> action row), never skipping a row.
        for (var z = zone - 1; z >= 1; z--) {
          if (zones[z].isNotEmpty) {
            _tvFocusZone(z);
            return true;
          }
        }
        return true;
      default:
        return false;
    }
  }

  void _tvPlayEpisode(int index) {
    _handlePlayAction(index);
    // Enter fullscreen after the rebuild so the player has the
    // selected episode; _enterTvFullscreen retries while loading.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _enterTvFullscreen();
    });
  }

  // ---- layout -------------------------------------------------------

  Widget _buildTvDetailPage(ThemeData theme, Size viewport) {
    final pad = viewport.width >= 1600
        ? 64.0
        : viewport.width >= 1100
        ? 48.0
        : 32.0;
    // No left poster (Jason真机反馈): the preview goes back to
    // the bigger size and sits lower, clear of the top edge.
    final previewWidth = math.min(viewport.width * 0.40, 680.0);
    final previewTopInset = viewport.height >= 1000
        ? 96.0
        : viewport.height >= 700
        ? 64.0
        : 40.0;
    final previewHeight = previewWidth * 9 / 16;
    final rate = _fullSubject?.rate ?? widget.subject.rate;
    final group = _selectedLine;

    return Stack(
      children: [
        // Poster backdrop with a solid fallback color underneath,
        // so a failed cover load never leaves a broken background.
        const Positioned.fill(child: ColoredBox(color: Color(0xFF14171D))),
        Positioned.fill(
          child: IgnorePointer(
            child: _tmdbBackdropUrl != null
                // TMDB backdrop art matched by title: sharp, wider
                // and more cinematic than the blurred poster. Load
                // failure falls back to the poster backdrop below.
                ? Opacity(
                    opacity: 0.55,
                    child: Image.network(
                      _tmdbBackdropUrl!,
                      key: const ValueKey('tv-detail-tmdb-backdrop'),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => _posterBackdrop(),
                    ),
                  )
                : _posterBackdrop(),
          ),
        ),
        // Neutral black scrims only (Jason: the old navy gradient
        // tinted the whole screen blue). Left/bottom stay dark
        // enough for white text; the art keeps its real colors.
        const Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              key: ValueKey('tv-detail-neutral-scrim'),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [Color(0xD9000000), Color(0x33000000)],
                ),
              ),
            ),
          ),
        ),
        const Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0xB3000000)],
                  stops: [0.45, 1.0],
                ),
              ),
            ),
          ),
        ),
        SafeArea(
          child: Column(
            children: [
              // Header (info + preview) is fixed, not scrollable:
              // focus ensureVisible in the rows below must not
              // shove the preview up against the top edge.
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 20, pad, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _buildTvInfoColumn(
                        theme,
                        viewport,
                        rate: rate,
                        episodeCount: group?.urls.length,
                      ),
                    ),
                    const SizedBox(width: 32),
                    Padding(
                      padding: EdgeInsets.only(top: previewTopInset),
                      child: _buildTvPreview(
                        theme,
                        previewWidth,
                        previewHeight,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 26),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(pad, 0, pad, 16),
                  children: [
                    _buildTvSourceRow(theme),
                    const SizedBox(height: 16),
                    _buildTvEpisodeRow(theme),
                    const SizedBox(height: 16),
                    _buildTvCast(theme),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _posterBackdrop() {
    return Opacity(
      opacity: 0.5,
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: CoverImage(
          imageUrl: widget.subject.cover,
          aspectRatio: 16 / 9,
          errorWidget: const ColoredBox(color: Color(0xFF232833)),
          placeholder: const ColoredBox(color: Color(0xFF232833)),
        ),
      ),
    );
  }

  Widget _buildTvInfoColumn(
    ThemeData theme,
    Size viewport, {
    required String rate,
    required int? episodeCount,
  }) {
    final source = _currentSource;
    final meta = <String>[
      if (source != null) '站源：${source.sourceName}',
      if (widget.subject.year != null && widget.subject.year!.isNotEmpty)
        '年份：${widget.subject.year}',
      if (source?.typeName != null && source!.typeName!.isNotEmpty)
        '类型：${source.typeName}',
      if (rate.isNotEmpty && rate != '0.0') '⭐ $rate',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconButton(
              focusNode: _backFocus,
              icon: const Icon(LucideIcons.chevronLeft, size: 30),
              color: Colors.white,
              onPressed: _leaveDetails,
            ),
            if (episodeCount != null && episodeCount > 1)
              Text(
                '更新至第$episodeCount集',
                style: const TextStyle(fontSize: 17, color: Color(0xFFE5E5EA)),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          widget.subject.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: viewport.width < 1100 ? 32 : 42,
            fontWeight: FontWeight.w800,
            color: Colors.white,
            height: 1.15,
          ),
        ),
        if (meta.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            meta.join('   '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 17, color: Color(0xFFE5E5EA)),
          ),
        ],
        if (_tvDescription.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            '简介：$_tvDescription',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 17,
              height: 1.55,
              color: Color(0xFFD1D1D6),
            ),
          ),
        ],
        const SizedBox(height: 18),
        // One clean action row: play (initial focus) + 演职人员/收藏/换源.
        Wrap(
          spacing: 14,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _buildTvPlayButton(theme),
            _buildTvSecondaryButton(
              theme,
              focusNode: _tvDescBtnFocus,
              icon: LucideIcons.users,
              label: '演职人员',
              onActivate: () => _tvFocusZone(4),
            ),
            _buildTvSecondaryButton(
              theme,
              focusNode: _tvFavoriteFocus,
              icon: LucideIcons.heart,
              label: _isFavorite ? '已收藏' : '收藏',
              selected: _isFavorite,
              onActivate: () => unawaited(_toggleTvFavorite()),
            ),
            _buildTvSecondaryButton(
              theme,
              focusNode: _tvSourcesBtnFocus,
              icon: LucideIcons.layers,
              label: '换源',
              onActivate: () => _tvFocusZone(2),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTvSecondaryButton(
    ThemeData theme, {
    required FocusNode focusNode,
    required IconData icon,
    required String label,
    required VoidCallback onActivate,
    bool selected = false,
  }) {
    return RemoteAction(
      focusNode: focusNode,
      onActivate: onActivate,
      child: GestureDetector(
        onTap: onActivate,
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: selected ? 0.26 : 0.14),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              // Selected is a quiet white edge + check; the bright
              // blue ring belongs to remote focus alone, so older
              // viewers can tell where the remote is (Jason).
              color: Colors.white.withValues(alpha: selected ? 0.6 : 0.28),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: Colors.white),
              const SizedBox(width: 10),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Ambient preview: plays so the source can be verified at a
  /// glance, but ExcludeFocus keeps it out of the D-pad path.
  Widget _buildTvPreview(ThemeData theme, double width, double height) {
    return SizedBox(
      key: const ValueKey('tv-detail-preview'),
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              width: width,
              height: height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Colors.black),
                  ExcludeFocus(
                    child: _buildVideoPlayer(
                      theme,
                      wideHeight: height,
                      tvPreview: true,
                    ),
                  ),
                  // Until the preview video actually starts, show
                  // TMDB art in its place (fallback: subject cover)
                  // instead of a black box.
                  if (_videoSize == null)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: _tmdbBackdropUrl != null
                            ? Image.network(
                                _tmdbBackdropUrl!,
                                key: const ValueKey(
                                  'tv-detail-preview-placeholder',
                                ),
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => CoverImage(
                                  imageUrl: widget.subject.cover,
                                  aspectRatio: 16 / 9,
                                  errorWidget: const ColoredBox(
                                    color: Color(0xFF232833),
                                  ),
                                  placeholder: const ColoredBox(
                                    color: Color(0xFF232833),
                                  ),
                                ),
                              )
                            : CoverImage(
                                key: const ValueKey(
                                  'tv-detail-preview-placeholder',
                                ),
                                imageUrl: widget.subject.cover,
                                aspectRatio: 16 / 9,
                                errorWidget: const ColoredBox(
                                  color: Color(0xFF232833),
                                ),
                                placeholder: const ColoredBox(
                                  color: Color(0xFF232833),
                                ),
                              ),
                      ),
                    ),
                  Positioned(
                    left: 10,
                    bottom: 10,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text(
                          '预览',
                          style: TextStyle(fontSize: 14, color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTvRowHeading(String title, {String? status}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: Color(0xFFC7C7CC),
            ),
          ),
          if (status != null) ...[
            const SizedBox(width: 16),
            Text(
              status,
              style: const TextStyle(fontSize: 18, color: Color(0xFFC7CBD4)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTvEpisodeRow(ThemeData theme) {
    final group = _selectedLine;
    final status = _isSearching
        ? '正在搜索播放源…'
        : _isOptimizing
        ? '正在选择最快播放源…'
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTvRowHeading('选集', status: status),
        if (group == null)
          Container(
            height: 48,
            alignment: Alignment.centerLeft,
            child: Text(
              _noSitesConfigured
                  ? '未配置有效视频源'
                  : _isSearching || _isOptimizing || _pendingSource != null
                  ? '正在加载资源…'
                  : '暂无资源',
              style: const TextStyle(fontSize: 16, color: Color(0xFFD1D1D6)),
            ),
          )
        else
          SizedBox(
            height: 38,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: group.urls.length + 2,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                if (i == 0) {
                  return _buildTvControlChip(
                    focusNode: _tvAutoplayFocus,
                    label: '自动连播 ${_autoPlayNext ? "开" : "关"}',
                    selected: _autoPlayNext,
                    onActivate: () =>
                        _refresh(() => _autoPlayNext = !_autoPlayNext),
                  );
                }
                if (i == 1) {
                  return _buildTvControlChip(
                    focusNode: _tvSortFocus,
                    label: _descending ? '倒序' : '正序',
                    selected: _descending,
                    onActivate: () =>
                        _refresh(() => _descending = !_descending),
                  );
                }
                final index = _tvEpisodeOrder()[i - 2];
                final isCurrent = _currentEpisodeIndex == index;
                return RemoteAction(
                  key: ValueKey('tv-episode-$index'),
                  focusNode: _episodeNode(index),
                  onActivate: () => _tvPlayEpisode(index),
                  child: GestureDetector(
                    onTap: () => _tvPlayEpisode(index),
                    child: Container(
                      height: 38,
                      constraints: const BoxConstraints(minWidth: 72),
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        // Light translucent like the 简介/收藏/换源
                        // buttons: deep-blue fill hid the backdrop.
                        color: Colors.white.withValues(
                          alpha: isCurrent ? 0.24 : 0.13,
                        ),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: Colors.white.withValues(
                            alpha: isCurrent ? 0.6 : 0.28,
                          ),
                          width: isCurrent ? 1.2 : 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isCurrent) ...[
                            const Icon(
                              LucideIcons.check,
                              size: 15,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 4),
                          ],
                          Text(
                            episodeLabel(group.titles[index], index),
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: isCurrent
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildTvControlChip({
    required FocusNode focusNode,
    required String label,
    required bool selected,
    required VoidCallback onActivate,
  }) {
    return RemoteAction(
      focusNode: focusNode,
      onActivate: onActivate,
      child: GestureDetector(
        onTap: onActivate,
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: selected ? 0.24 : 0.13),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: Colors.white.withValues(alpha: selected ? 0.6 : 0.28),
              width: selected ? 1.2 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                const Icon(LucideIcons.check, size: 15, color: Colors.white),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTvSourceRow(ThemeData theme) {
    final sources = _tvOrderedSources();
    final source = _currentSource;
    final lines = source?.playGroups ?? const <PlayGroup>[];
    final versions = source == null
        ? const <VideoDetail>[]
        : _tvVersionsOf(source);
    final prefixCount =
        (lines.length > 1 ? lines.length : 0) +
        (versions.length > 1 ? versions.length : 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTvRowHeading('播放源', status: _isSearching ? '正在全网搜索源站…' : null),
        if (sources.isEmpty)
          Container(
            height: 48,
            alignment: Alignment.centerLeft,
            child: Text(
              _noSitesConfigured ? '未配置有效视频源' : '未搜到资源',
              style: const TextStyle(fontSize: 18, color: Color(0xFFD1D1D6)),
            ),
          )
        else
          SizedBox(
            height: 38,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: prefixCount + sources.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                if (lines.length > 1 && i < lines.length) {
                  return _buildTvControlChip(
                    focusNode: _tvLineNode(i),
                    label: lines[i].name,
                    selected: _lineIndex == i,
                    onActivate: () => _refresh(() {
                      _failedPlaybackUrls.clear();
                      final previousUrl =
                          _selectedLine!.urls[_currentEpisodeIndex];
                      _lineIndex = i;
                      _boundEpisodeIndex(source!);
                      if (_selectedLine?.urls[_currentEpisodeIndex] !=
                          previousUrl) {
                        _videoSize = null;
                      }
                      _prepareTvBoxPlayback();
                    }),
                  );
                }
                final versionIndex = i - (lines.length > 1 ? lines.length : 0);
                if (versions.length > 1 && versionIndex < versions.length) {
                  final version = versions[versionIndex];
                  return _buildTvControlChip(
                    focusNode: _tvVersionNode(version),
                    label: '资源 ${versionIndex + 1}',
                    selected: version == source,
                    onActivate: () {
                      if (version != source) unawaited(_switchSource(version));
                    },
                  );
                }
                final res = sources[i - prefixCount];
                final isCurrent = res == _currentSource;
                final quality = _qualityInfoMap[res];
                final sub = [
                  if (isCurrent) '当前',
                  if (_tvVersionsOf(res).length > 1)
                    '${_tvVersionsOf(res).length} 个版本'
                  else if (res.playGroups.isEmpty)
                    '选择后加载'
                  else
                    '${res.playGroups.first.urls.length} 集',
                  if (quality != null && !quality.hasError) quality.quality,
                ].join(' · ');
                return RemoteAction(
                  key: ValueKey('tv-source-${identityHashCode(res)}'),
                  focusNode: _sourceNode(res),
                  onActivate: () => unawaited(_switchSource(res)),
                  child: GestureDetector(
                    onTap: () => unawaited(_switchSource(res)),
                    child: Container(
                      // Narrow single-row card: source name and
                      // episode count on one line (Jason真机反馈),
                      // so more sources fit on screen.
                      constraints: const BoxConstraints(
                        minWidth: 120,
                        maxWidth: 230,
                      ),
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(
                          alpha: isCurrent ? 0.24 : 0.13,
                        ),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: Colors.white.withValues(
                            alpha: isCurrent ? 0.6 : 0.28,
                          ),
                          width: isCurrent ? 1.2 : 1,
                        ),
                      ),
                      // Center with widthFactor keeps the card
                      // content-width instead of stretching to
                      // maxWidth, so more sources fit per row.
                      child: Center(
                        widthFactor: 1,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isCurrent) ...[
                              const Icon(
                                LucideIcons.check,
                                size: 15,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 4),
                            ],
                            Flexible(
                              child: Text(
                                sub.isEmpty
                                    ? res.sourceName
                                    : '${res.sourceName}  $sub',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: isCurrent
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  FocusNode _tvCastNode(int index) => _tvCastFocus.putIfAbsent(
    index,
    () => FocusNode(debugLabel: 'tv-detail-cast-$index'),
  );

  /// 演职人员 (TMDB cast): replaces the old duplicated 剧情简介
  /// block — the synopsis already sits in the info column above
  /// (Jason). Remote-reachable row, one strong focus frame;
  /// a TMDB miss shows 暂无演职人员 quietly.
  Widget _buildTvCast(ThemeData theme) {
    final cast = _tmdbDetails?.cast ?? const <TmdbCastMember>[];
    return Column(
      key: const ValueKey('tv-detail-cast'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTvRowHeading('演职人员'),
        if (cast.isEmpty)
          RemoteAction(
            focusNode: _tvDescFocus,
            onActivate: () {},
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
              ),
              child: const Text(
                '暂无演职人员',
                style: TextStyle(fontSize: 17, color: Color(0xFFD1D1D6)),
              ),
            ),
          )
        else
          SizedBox(
            height: 148,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: cast.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final member = cast[index];
                return RemoteAction(
                  focusNode: _tvCastNode(index),
                  onActivate: () {},
                  child: SizedBox(
                    width: 92,
                    child: Column(
                      children: [
                        ClipOval(
                          child: SizedBox(
                            width: 72,
                            height: 72,
                            child: member.profileUrl == null
                                ? ColoredBox(
                                    color: Colors.white.withValues(alpha: 0.1),
                                    child: const Icon(
                                      LucideIcons.user,
                                      color: Colors.white38,
                                      size: 30,
                                    ),
                                  )
                                : CoverImage(
                                    imageUrl: member.profileUrl!,
                                    aspectRatio: 1,
                                  ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          member.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (member.character.isNotEmpty)
                          Text(
                            member.character,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Color(0xFFC7CBD4),
                              fontSize: 13,
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
