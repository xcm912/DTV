part of 'video_detail.dart';

/// TV-only detail layout (scheme B, batch B). The desktop/phone
/// layout in video_detail.dart is untouched; this file is only
/// built when isTvMode is true. It reuses the page state and the
/// existing play / switch-source / favorite callbacks — no business
/// logic is duplicated here.
///
/// Focus model: six explicit zones (back / play / secondary
/// actions / episodes / sources / description), matching the
/// visual rows so down from play lands on 选集/换源/收藏 before
/// the episode row (Jason真机反馈). Up/down moves between zones with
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

  // ---- favorite (existing config storage, first UI for it) ----------

  Future<void> _loadTvFavorite() async {
    try {
      final favorites = await ref.read(configServiceProvider).getFavorites();
      if (!mounted) return;
      final found = favorites.any((f) => f.searchTitle == widget.subject.title);
      if (found != _isFavorite) _refresh(() => _isFavorite = found);
    } catch (_) {}
  }

  Future<void> _toggleTvFavorite() async {
    final config = ref.read(configServiceProvider);
    try {
      final favorites = await config.getFavorites();
      final existing = favorites
          .where((f) => f.searchTitle == widget.subject.title)
          .toList();
      if (existing.isNotEmpty) {
        favorites.removeWhere((f) => f.searchTitle == widget.subject.title);
      } else {
        favorites.insert(
          0,
          Favorite(
            title: widget.subject.title,
            sourceName: _currentSource?.sourceName ?? '',
            cover: widget.subject.cover,
            year: widget.subject.year ?? '',
            totalEpisodes: _selectedLine?.urls.length ?? 0,
            saveTime: DateTime.now().millisecondsSinceEpoch ~/ 1000,
            searchTitle: widget.subject.title,
          ),
        );
      }
      await config.saveFavorites(favorites);
      if (mounted) _refresh(() => _isFavorite = existing.isEmpty);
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
      [_tvPlayFocus],
      [_tvEpisodesBtnFocus, _tvSourcesBtnFocus, _tvFavoriteFocus],
      [
        if (group != null) ...[
          _tvAutoplayFocus,
          _tvSortFocus,
          for (final i in _tvEpisodeOrder()) _episodeNode(i),
        ],
      ],
      [
        if (source != null && source.playGroups.length > 1)
          for (var i = 0; i < source.playGroups.length; i++) _tvLineNode(i),
        if (source != null && _tvVersionsOf(source).length > 1)
          for (final v in _tvVersionsOf(source)) _tvVersionNode(v),
        for (final s in _tvOrderedSources()) _sourceNode(s),
      ],
      [_tvDescFocus],
    ];
  }

  FocusNode? _tvZoneDefault(int zone, List<FocusNode> nodes) {
    if (nodes.isEmpty) return null;
    final remembered = _tvZoneMemory[zone];
    if (remembered != null && nodes.contains(remembered)) return remembered;
    return switch (zone) {
      1 => _tvPlayFocus,
      3 => _episodeNode(_currentEpisodeIndex),
      4 => _currentSource == null ? nodes.first : _sourceNode(_currentSource!),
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
        // Up walks the visual rows one at a time (episodes ->
        // secondary actions -> play), never skipping a row.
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
    final previewWidth = math.min(viewport.width * 0.40, 680.0);
    // Preview sits lower, roughly aligned with the title block,
    // instead of hugging the top edge (Jason真机反馈).
    final previewTopInset = viewport.width >= 1600
        ? 110.0
        : viewport.width >= 1100
        ? 96.0
        : 64.0;
    final previewHeight = previewWidth * 9 / 16;
    final rate = _fullSubject?.rate ?? widget.subject.rate;
    final group = _selectedLine;

    return Stack(
      children: [
        // Poster backdrop with a solid fallback color underneath,
        // so a failed cover load never leaves a broken background.
        const Positioned.fill(child: ColoredBox(color: Color(0xFF0B0E14))),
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
        const Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [Color(0xE60B0E14), Color(0x800B0E14)],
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
                    _buildTvEpisodeRow(theme),
                    const SizedBox(height: 16),
                    _buildTvSourceRow(theme),
                    const SizedBox(height: 16),
                    _buildTvDescription(theme),
                  ],
                ),
              ),
              _buildTvHintBar(theme),
            ],
          ),
        ),
      ],
    );
  }

  Widget _posterBackdrop() {
    return Opacity(
      opacity: 0.32,
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: CoverImage(
          imageUrl: widget.subject.cover,
          aspectRatio: 16 / 9,
          errorWidget: const ColoredBox(color: Color(0xFF141A26)),
          placeholder: const ColoredBox(color: Color(0xFF141A26)),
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
    final meta = <String>[
      if (rate.isNotEmpty && rate != '0.0') '⭐ $rate',
      if (widget.subject.year != null && widget.subject.year!.isNotEmpty)
        widget.subject.year!,
      if (episodeCount != null) '$episodeCount 集',
      if (_currentSource != null) '当前源：${_currentSource!.sourceName}',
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
            if (widget.subject.year != null && widget.subject.year!.isNotEmpty)
              Text(
                widget.subject.year!,
                style: const TextStyle(
                  fontSize: 18,
                  letterSpacing: 3,
                  color: Color(0xFFFFD166),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          widget.subject.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: viewport.width < 1100 ? 34 : 44,
            fontWeight: FontWeight.w800,
            color: Colors.white,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          meta.join('  ·  '),
          style: const TextStyle(fontSize: 18, color: Color(0xFFD7DCE6)),
        ),
        if (_tvDescription.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            _tvDescription,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 18,
              height: 1.55,
              color: Color(0xFFC9D1DE),
            ),
          ),
        ],
        const SizedBox(height: 20),
        // Play on its own row, secondary actions on the next, so
        // D-pad down walks the rows exactly as they look.
        _buildTvPlayButton(theme),
        const SizedBox(height: 12),
        Wrap(
          spacing: 14,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _buildTvSecondaryButton(
              theme,
              focusNode: _tvEpisodesBtnFocus,
              icon: LucideIcons.listVideo,
              label: '选集',
              onActivate: () => _tvFocusZone(3),
            ),
            _buildTvSecondaryButton(
              theme,
              focusNode: _tvSourcesBtnFocus,
              icon: LucideIcons.layers,
              label: '换源',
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
          height: 60,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          decoration: BoxDecoration(
            color: selected
                ? const Color(0xFF24365C)
                : Colors.white.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? RemoteAction.focusBorderColor
                  : Colors.white.withValues(alpha: 0.28),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 24, color: Colors.white),
              const SizedBox(width: 10),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 19,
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
              color: Color(0xFFAEB8C8),
            ),
          ),
          if (status != null) ...[
            const SizedBox(width: 16),
            Text(
              status,
              style: const TextStyle(fontSize: 18, color: Color(0xFF8B96A9)),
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
              style: const TextStyle(fontSize: 16, color: Color(0xFFC9D1DE)),
            ),
          )
        else
          SizedBox(
            height: 44,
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
                  focusNode: _episodeNode(index),
                  onActivate: () => _tvPlayEpisode(index),
                  child: GestureDetector(
                    onTap: () => _tvPlayEpisode(index),
                    child: Container(
                      height: 44,
                      constraints: const BoxConstraints(minWidth: 88),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? const Color(0xFF24365C)
                            : const Color(0xFF1A2130),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isCurrent
                              ? RemoteAction.focusBorderColor
                              : const Color(0xFF2B3548),
                        ),
                      ),
                      child: Text(
                        group.titles[index],
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: isCurrent
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: Colors.white,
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
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? const Color(0xFF24365C) : const Color(0xFF161D2A),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF28334A)),
          ),
          child: Text(
            label,
            style: const TextStyle(fontSize: 18, color: Color(0xFFC9D1DE)),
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
              style: const TextStyle(fontSize: 18, color: Color(0xFFC9D1DE)),
            ),
          )
        else
          SizedBox(
            height: 44,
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
                  focusNode: _sourceNode(res),
                  onActivate: () => unawaited(_switchSource(res)),
                  child: GestureDetector(
                    onTap: () => unawaited(_switchSource(res)),
                    child: Container(
                      // Narrow single-row card: source name and
                      // episode count on one line (Jason真机反馈),
                      // so more sources fit on screen.
                      constraints: const BoxConstraints(
                        minWidth: 150,
                        maxWidth: 260,
                      ),
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? const Color(0xFF1D2C4A)
                            : const Color(0xFF161D2A),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isCurrent
                              ? RemoteAction.focusBorderColor
                              : const Color(0xFF28334A),
                        ),
                      ),
                      // Center with widthFactor keeps the card
                      // content-width instead of stretching to
                      // maxWidth, so more sources fit per row.
                      child: Center(
                        widthFactor: 1,
                        child: Text(
                          sub.isEmpty
                              ? res.sourceName
                              : '${res.sourceName}  $sub',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: isCurrent
                                ? FontWeight.w800
                                : FontWeight.w600,
                            color: Colors.white,
                          ),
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

  Widget _buildTvDescription(ThemeData theme) {
    final description = _tvDescription;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTvRowHeading('剧情简介'),
        RemoteAction(
          focusNode: _tvDescFocus,
          onActivate: () => _refresh(() => _tvDescExpanded = !_tvDescExpanded),
          child: GestureDetector(
            onTap: () => _refresh(() => _tvDescExpanded = !_tvDescExpanded),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF28334A)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    description.isEmpty ? '暂无详情介绍' : description,
                    maxLines: _tvDescExpanded ? null : 2,
                    overflow: _tvDescExpanded
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 18,
                      height: 1.6,
                      color: Color(0xFFD7DCE6),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _tvDescExpanded
                            ? LucideIcons.chevronUp
                            : LucideIcons.chevronDown,
                        size: 20,
                        color: const Color(0xFF8FC1FF),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _tvDescExpanded ? '收起简介' : '展开简介',
                        style: const TextStyle(
                          fontSize: 18,
                          color: Color(0xFF8FC1FF),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTvHintBar(ThemeData theme) {
    const style = TextStyle(fontSize: 16, color: Color(0xFF9AA7BA));
    const bold = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.bold,
      color: Colors.white,
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(
        color: Color(0xFF070A10),
        border: Border(top: BorderSide(color: Color(0xFF1C2536))),
      ),
      child: const Wrap(
        alignment: WrapAlignment.center,
        spacing: 28,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '确认 ', style: bold),
                TextSpan(text: '播放/全屏', style: style),
              ],
            ),
          ),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '方向键 ', style: bold),
                TextSpan(text: '移动', style: style),
              ],
            ),
          ),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '返回 ', style: bold),
                TextSpan(text: '上一级', style: style),
              ],
            ),
          ),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '播放键 ', style: bold),
                TextSpan(text: '任意位置全屏', style: style),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
