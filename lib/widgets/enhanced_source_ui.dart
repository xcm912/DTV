import 'package:flutter/material.dart';

import 'remote_action.dart';

enum SourcePalette {
  overview(Color(0xFF5942DF), Color(0xFF185DC8)),
  tvBox(Color(0xFF2458D3), Color(0xFF087E9D)),
  hiker(Color(0xFF9236BE), Color(0xFFBA2F73)),
  web(Color(0xFF006B61), Color(0xFF087A9D)),
  iduanju(Color(0xFF805D28), Color(0xFF9B7240)),
  webdav(Color(0xFF0E7490), Color(0xFF155E75)),
  emby(Color(0xFF52B54B), Color(0xFF1F7A4D));

  const SourcePalette(this.seed, this.end);

  final Color seed;
  final Color end;

  ColorScheme scheme(Brightness brightness) =>
      ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
}

class SourcePageShell extends StatelessWidget {
  const SourcePageShell({
    super.key,
    required this.title,
    required this.body,
    required this.palette,
    this.actions,
    this.maxWidth = 1000,
  });

  final String title;
  final Widget body;
  final SourcePalette palette;
  final List<Widget>? actions;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = palette.scheme(theme.brightness);
    final background = Color.alphaBlend(
      colors.primary.withValues(alpha: .05),
      theme.scaffoldBackgroundColor,
    );
    return Theme(
      data: theme.copyWith(
        colorScheme: colors,
        scaffoldBackgroundColor: background,
        switchTheme: const SwitchThemeData(),
        chipTheme: theme.chipTheme.copyWith(
          backgroundColor: colors.surfaceContainerLow,
          selectedColor: colors.primaryContainer,
          side: BorderSide(color: colors.outlineVariant),
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 12),
          color: colors.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: colors.outlineVariant),
          ),
        ),
        listTileTheme: ListTileThemeData(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 6,
          ),
          titleTextStyle: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
          subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
      ),
      child: Scaffold(
        appBar: AppBar(
          title: Text(title),
          actions: actions,
          backgroundColor: background,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: TvFirstFocus(child: body),
            ),
          ),
        ),
      ),
    );
  }
}

class SourceIntro extends StatelessWidget {
  const SourceIntro({
    super.key,
    required this.title,
    required this.description,
    required this.icon,
    required this.palette,
    this.count,
    this.enabled,
    this.actions = const [],
  });
  final String title, description;
  final IconData icon;
  final SourcePalette palette;
  final int? count, enabled;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      margin: const EdgeInsets.only(bottom: 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette.seed, palette.end],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SourceIcon(icon: icon, size: 46, onGradient: true),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            description,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: Colors.white.withValues(alpha: .94),
              height: 1.55,
            ),
          ),
          if (count != null) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _count('$count 个源'),
                if (enabled != null) _count('$enabled 个已启用'),
              ],
            ),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 18),
            Theme(
              data: theme.copyWith(
                filledButtonTheme: FilledButtonThemeData(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: palette.seed,
                  ),
                ),
                outlinedButtonTheme: OutlinedButtonThemeData(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white70),
                  ),
                ),
                textButtonTheme: TextButtonThemeData(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                ),
                colorScheme: colors.copyWith(onSurface: Colors.white),
              ),
              child: Wrap(spacing: 10, runSpacing: 8, children: actions),
            ),
          ],
        ],
      ),
    );
  }

  Widget _count(String label) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: .16),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
    ),
  );
}

class SourceListTile extends StatelessWidget {
  const SourceListTile({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.onTap,
    required this.actions,
  });

  final Widget leading;
  final Widget title;
  final Widget? subtitle;
  final VoidCallback? onTap;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stackActions = constraints.maxWidth < 400 && actions.length > 1;
        final tile = TvFocusBorder(
          child: ListTile(
          leading: leading,
          title: title,
          subtitle: subtitle,
          onTap: onTap,
          trailing: stackActions
              ? null
              : Row(mainAxisSize: MainAxisSize.min, children: actions),
          ),
        );
        if (!stackActions) return tile;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            tile,
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: Wrap(alignment: WrapAlignment.end, children: actions),
            ),
          ],
        );
      },
    );
  }
}

class SourceIcon extends StatelessWidget {
  const SourceIcon({
    super.key,
    required this.icon,
    this.size = 40,
    this.palette,
    this.onGradient = false,
  });
  final IconData icon;
  final double size;
  final SourcePalette? palette;
  final bool onGradient;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = palette?.scheme(theme.brightness) ?? theme.colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: onGradient
            ? Colors.white.withValues(alpha: .19)
            : colors.primaryContainer,
        borderRadius: BorderRadius.circular(size * .28),
      ),
      child: Icon(
        icon,
        size: size * .5,
        color: onGradient ? Colors.white : colors.onPrimaryContainer,
      ),
    );
  }
}
