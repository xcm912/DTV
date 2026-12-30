part of 'video_detail.dart';

/// Mobile (iOS / Android phone & tablet, non-TV) detail layout.
/// Windows 恢复旧详情格局（Jason 1.1.40 真机反馈平板格局字太小
/// 眼睛花，暂时不改），不走这里。
///
/// Jason真机要求（1.1.37 修订）：平板横版左边影视名称+简介，
/// 右边播放窗口，下面选集和源站左右一分为二，再下面演职人员
/// 并排显示；手机竖版选集/源站同样左右并排（紧凑列），演职在下方。播放器进页即挂载、选源就绪自动播放（恢复
/// 1.1.34 已验证路径——1.1.35 改成点播放才挂载后，自动选源
/// 拿到的播放地址闲置过期，iPad 上播什么都超时）。TV 与
/// Windows 不走这里（build 里平台门控），业务状态/选源/测速/
/// 续播全部复用 _VideoDetailPageState 既有逻辑，本文件只排版。
extension _MobileDetail on _VideoDetailPageState {
  static const _mobileBg = Color(0xFF18202B);
  static const _mobileCard = Color(0xFF26313F);
  static const _mobileSecondary = Color(0xFFD7DEE8);

  bool get _isMobileDetail {
    final platform = Theme.of(context).platform;
    if (platform != TargetPlatform.iOS &&
        platform != TargetPlatform.android) {
      return false;
    }
    return !isTvMode(context, ref.read(androidTvProvider).value ?? false);
  }

  /// Kick off the TMDB details lookup once, from the first mobile
  /// build (TV never reaches here, Windows neither). Fire and
  /// forget: the page renders source data immediately and upgrades
  /// artwork/meta/cast in place when TMDB answers.
  void _ensureMobileTmdb() {
    if (_mobileTmdbRequested) return;
    _mobileTmdbRequested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final settings = await ref
            .read(configServiceProvider)
            .getTmdbSettings();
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
          _refresh(() => _tmdbDetails = details);
        }
      } catch (_) {}
    });
  }

  /// Big play button: the player is already mounted and autoplays
  /// when the source is ready (pre-1.1.35 behaviour), so the button
  /// enters fullscreen; after a failure it retries with a fresh
  /// playback address instead of fullscreening a dead player.
  void _onMobilePlayTap() {
    if (_currentSource == null) return;
    final player = _playerKey.currentState;
    if (player?.hasPlaybackError == true) {
      unawaited(_refreshPlayback());
      return;
    }
    if (player?.enterFullscreen() == true) return;
    _handlePlayAction(_currentEpisodeIndex);
  }

  Widget _buildMobilePlayer(ThemeData theme) {
    return KeyedSubtree(
      key: const ValueKey('mobile-detail-player'),
      child: _buildVideoPlayer(theme),
    );
  }

  Widget _buildMobileDetailPage(ThemeData theme, Size viewport) {
    _ensureMobileTmdb();
    final isTablet = viewport.shortestSide >= 600;
    final landscape = viewport.width > viewport.height;
    return Scaffold(
      backgroundColor: _mobileBg,
      body: isTablet && landscape
          ? _buildMobileTabletLandscape(theme, viewport)
          : _buildMobilePortrait(theme, viewport, isTablet: isTablet),
    );
  }

  // ---- phone / tablet portrait ------------------------------------

  Widget _buildMobilePortrait(
    ThemeData theme,
    Size viewport, {
    required bool isTablet,
  }) {
    final horizontal = isTablet ? 32.0 : 20.0;
    return CustomScrollView(
      key: const ValueKey('mobile-detail-scroll'),
      controller: _mobileScrollController,
      slivers: [
        SliverToBoxAdapter(child: _buildMobileHeader(theme, viewport)),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(horizontal, 4, horizontal, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildMobileMeta(theme),
                const SizedBox(height: 16),
                _buildMobilePlayer(theme),
                const SizedBox(height: 16),
                _buildMobilePlayButton(theme),
                const SizedBox(height: 8),
                _buildMobileActionRow(theme),
                _buildMobileDescription(theme),
                const SizedBox(height: 20),
                _buildMobileSourceSection(
                  theme,
                  split: true,
                  compact: !isTablet,
                ),
                _buildMobileCastSection(theme),
                const SizedBox(height: 48),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Top strip: TMDB backdrop/poster art with back button and
  /// title. The player window sits directly below (always mounted,
  /// autoplays when the source is ready).
  Widget _buildMobileHeader(ThemeData theme, Size viewport) {
    final art =
        _tmdbDetails?.backdropUrl ??
        _tmdbDetails?.posterUrl ??
        widget.subject.cover;
    return SizedBox(
      key: const ValueKey('mobile-detail-header'),
      height: 190,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CoverImage(imageUrl: art, aspectRatio: 16 / 9),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, _mobileBg],
                stops: [0.35, 1],
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: IconButton(
                  key: const ValueKey('mobile-detail-back'),
                  icon: const Icon(
                    LucideIcons.chevronLeft,
                    color: Colors.white,
                    size: 28,
                  ),
                  onPressed: _leaveDetails,
                ),
              ),
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 12,
            child: Text(
              widget.subject.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 28,
                fontWeight: FontWeight.w900,
                height: 1.15,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileMeta(ThemeData theme) {
    final details = _tmdbDetails;
    final parts = <String>[
      if (details?.releaseDate != null)
        details!.releaseDate!
      else if (widget.subject.year != null && widget.subject.year!.isNotEmpty)
        widget.subject.year!,
      if (details != null && details.genres.isNotEmpty)
        details.genres.take(3).join('/'),
      if (details?.runtimeMinutes != null) '${details!.runtimeMinutes} 分钟',
      if ((_fullSubject?.rate ?? widget.subject.rate).isNotEmpty &&
          (_fullSubject?.rate ?? widget.subject.rate) != '0.0')
        '⭐ ${_fullSubject?.rate ?? widget.subject.rate}',
      if (_selectedLine != null && _selectedLine!.urls.length > 1)
        '共 ${_selectedLine!.urls.length} 集',
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Text(
      key: const ValueKey('mobile-detail-meta'),
      parts.join(' · '),
      style: const TextStyle(color: _mobileSecondary, fontSize: 14),
    );
  }

  Widget _buildMobilePlayButton(ThemeData theme) {
    final ready = _currentSource != null;
    final group = _selectedLine;
    final label = !ready
        ? (_isSearching || _isOptimizing || _autoSelecting
              ? '正在搜索播放源…'
              : '暂无可用播放源')
        : group != null && group.urls.length > 1
        ? '播放 第${_currentEpisodeIndex + 1}集'
        : '播放';
    final sub = ready
        ? [
            _currentSource!.sourceName,
            if (group != null && group.name.isNotEmpty) group.name,
          ].join(' · ')
        : null;
    return FilledButton(
      key: const ValueKey('mobile-detail-play'),
      onPressed: ready ? _onMobilePlayTap : null,
      style: FilledButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        disabledBackgroundColor: Colors.white24,
        disabledForegroundColor: Colors.white54,
        minimumSize: const Size.fromHeight(60),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(LucideIcons.play, size: 22),
              const SizedBox(width: 8),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          if (sub != null)
            Text(
              sub,
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
        ],
      ),
    );
  }

  Widget _buildMobileActionRow(ThemeData theme) {
    Widget action(
      IconData icon,
      String label,
      VoidCallback onTap, {
      Key? key,
      Color? iconColor,
    }) {
      return Expanded(
        child: InkWell(
          key: key,
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              children: [
                Icon(icon, color: iconColor ?? Colors.white, size: 24),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: const TextStyle(color: _mobileSecondary, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      key: const ValueKey('mobile-detail-actions'),
      children: [
        action(LucideIcons.search, '搜索', () {
          _playerKey.currentState?.pauseForNavigation();
          GoRouter.of(context).go('/search');
        }),
        action(
          _isFavorite ? Icons.favorite : LucideIcons.heart,
          _isFavorite ? '已收藏' : '收藏',
          () => unawaited(_toggleTvFavorite()),
          key: const ValueKey('mobile-detail-favorite'),
          iconColor: _isFavorite ? Colors.redAccent : null,
        ),
        action(LucideIcons.moreHorizontal, '更多', _showMobileMoreSheet),
      ],
    );
  }

  void _showMobileMoreSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _mobileCard,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(LucideIcons.refreshCw, color: Colors.white),
              title: const Text('重新测速', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(sheetContext);
                _queueProbes(_availableSources, refresh: true);
              },
            ),
            ListTile(
              leading: Icon(
                _autoPlayNext ? LucideIcons.playCircle : LucideIcons.stopCircle,
                color: Colors.white,
              ),
              title: Text(
                '自动连播：${_autoPlayNext ? '开' : '关'}',
                style: const TextStyle(color: Colors.white),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                _refresh(() => _autoPlayNext = !_autoPlayNext);
              },
            ),
            ListTile(
              leading: const Icon(LucideIcons.arrowUpDown, color: Colors.white),
              title: Text(
                '选集排序：${_descending ? '倒序' : '正序'}',
                style: const TextStyle(color: Colors.white),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                _refresh(() => _descending = !_descending);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileDescription(ThemeData theme) {
    final description =
        _tmdbDetails?.overview ??
        _fullSubject?.description ??
        _currentSource?.desc ??
        widget.subject.description;
    if (description == null || description.isEmpty) {
      return const SizedBox.shrink();
    }
    return GestureDetector(
      key: const ValueKey('mobile-detail-description'),
      onTap: () => _refresh(() => _mobileDescExpanded = !_mobileDescExpanded),
      child: Text(
        description,
        maxLines: _mobileDescExpanded ? null : 3,
        overflow: _mobileDescExpanded
            ? TextOverflow.visible
            : TextOverflow.ellipsis,
        style: const TextStyle(
          color: _mobileSecondary,
          fontSize: 14,
          height: 1.6,
        ),
      ),
    );
  }

  /// Source + episode section, episodes and sources side by side
  /// on phone and tablet alike (换源/选集/测速/版本/线路 all stay),
  /// restyled dark. [compact] trims paddings/labels for phone width.
  Widget _buildMobileSourceSection(
    ThemeData theme, {
    bool split = false,
    bool compact = false,
  }) {
    // Full dark theme for the panel: copying only surface/onSurface
    // left primary and the text theme at the light theme's black,
    // so source names, the current episode chip and the column
    // headers rendered black on the dark card (Jason真机：页面黑，
    // 字也是黑，看不见了).
    final darkTheme = theme.copyWith(
      brightness: Brightness.dark,
      colorScheme: theme.colorScheme.copyWith(
        brightness: Brightness.dark,
        primary: Colors.white,
        onPrimary: Colors.black,
        surface: _mobileCard,
        onSurface: Colors.white,
        secondary: _mobileSecondary,
        outline: Colors.white24,
      ),
      textTheme: theme.textTheme.apply(
        bodyColor: Colors.white,
        displayColor: Colors.white,
      ),
      iconTheme: const IconThemeData(color: Colors.white),
      dividerColor: Colors.white24,
    );
    return Column(
      key: const ValueKey('mobile-detail-sources'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _currentSource == null
                    ? '播放源'
                    : '${_currentSource!.sourceName}'
                          '${_selectedLine != null && _selectedLine!.name.isNotEmpty ? ' · ${_selectedLine!.name}' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (_isSearching || _isOptimizing)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Theme(
          data: darkTheme,
          child: split
              ? _buildMobileSplitPanel(darkTheme, compact: compact)
              : _buildEpisodePanel(darkTheme, 340),
        ),
      ],
    );
  }

  /// Episodes left, sources right, each with its own header and
  /// independently scrolling content instead of a tab switch. Both
  /// reuse the existing tab bodies, so current episode/source
  /// marks, speed info and re-probe stay.
  Widget _buildMobileSplitPanel(ThemeData theme, {bool compact = false}) {
    Widget column({
      required Key key,
      required String title,
      required Widget child,
    }) {
      return Container(
        key: key,
        height: 340,
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: theme.dividerColor),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: theme.dividerColor)),
              ),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            Expanded(child: child),
          ],
        ),
      );
    }

    return Row(
      key: const ValueKey('mobile-detail-split'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: column(
            key: const ValueKey('mobile-detail-episodes'),
            title: '选集',
            child: _buildEpisodeTab(theme, compact: compact),
          ),
        ),
        SizedBox(width: compact ? 10 : 16),
        Expanded(
          child: column(
            key: const ValueKey('mobile-detail-source-column'),
            title: '源站',
            child: _buildSourceTab(theme, compact: compact),
          ),
        ),
      ],
    );
  }

  Widget _buildMobileCastSection(ThemeData theme) {
    final cast = _tmdbDetails?.cast ?? const <TmdbCastMember>[];
    if (cast.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('mobile-detail-cast'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 24),
        const Text(
          '演职人员',
          style: TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 132,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: cast.length,
            separatorBuilder: (_, _) => const SizedBox(width: 16),
            itemBuilder: (context, index) {
              final member = cast[index];
              return SizedBox(
                width: 76,
                child: Column(
                  children: [
                    ClipOval(
                      child: SizedBox(
                        width: 64,
                        height: 64,
                        child: member.profileUrl == null
                            ? const ColoredBox(
                                color: _mobileCard,
                                child: Icon(
                                  LucideIcons.user,
                                  color: Colors.white38,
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
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                    if (member.character.isNotEmpty)
                      Text(
                        member.character,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFFB9C4D4),
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // ---- tablet landscape --------------------------------------------

  Widget _buildMobileTabletLandscape(ThemeData theme, Size viewport) {
    final art =
        _tmdbDetails?.backdropUrl ??
        _tmdbDetails?.posterUrl ??
        widget.subject.cover;
    // Jason布局：左边名称+简介，右边播放窗口，下面演职人员一排，
    // 再下面选集/源站左右一分为二。整页滚动，侧栏已由根导航去掉。
    return Stack(
      children: [
        Positioned.fill(
          child: CoverImage(imageUrl: art, aspectRatio: 16 / 9),
        ),
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [_mobileBg, Colors.transparent],
                stops: [0.45, 1],
              ),
            ),
          ),
        ),
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, _mobileBg],
                stops: [0.55, 1],
              ),
            ),
          ),
        ),
        SafeArea(
          child: SingleChildScrollView(
            key: const ValueKey('mobile-detail-tablet-scroll'),
            controller: _mobileScrollController,
            padding: const EdgeInsets.fromLTRB(32, 16, 32, 48),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: viewport.width * 0.38,
                      child: Column(
                        key: const ValueKey('mobile-detail-tablet-left'),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: IconButton(
                              key: const ValueKey('mobile-detail-back'),
                              icon: const Icon(
                                LucideIcons.chevronLeft,
                                color: Colors.white,
                                size: 28,
                              ),
                              onPressed: _leaveDetails,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            widget.subject.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 36,
                              fontWeight: FontWeight.w900,
                              height: 1.15,
                            ),
                          ),
                          const SizedBox(height: 12),
                          _buildMobileMeta(theme),
                          const SizedBox(height: 20),
                          _buildMobilePlayButton(theme),
                          const SizedBox(height: 8),
                          _buildMobileActionRow(theme),
                          _buildMobileDescription(theme),
                        ],
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      child: Column(
                        key: const ValueKey('mobile-detail-tablet-right'),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 48),
                          _buildMobilePlayer(theme),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 28),
                _buildMobileSourceSection(theme, split: true),
                _buildMobileCastSection(theme),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
