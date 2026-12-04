import 'package:flutter/material.dart';

class SourcePageShell extends StatelessWidget {
  const SourcePageShell({super.key, required this.title, required this.body});
  final String title;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title, style: const TextStyle(fontSize: 20,
        fontWeight: FontWeight.w700, letterSpacing: -.5)),
        backgroundColor: theme.scaffoldBackgroundColor,
        surfaceTintColor: Colors.transparent, elevation: 0),
      body: SafeArea(top: false, child: Align(alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1000),
          child: Theme(data: theme.copyWith(
            cardTheme: CardThemeData(elevation: 0, margin: const EdgeInsets.only(bottom: 12),
              color: theme.colorScheme.surface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: theme.dividerColor.withValues(alpha: .5)))),
            listTileTheme: ListTileThemeData(contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
              titleTextStyle: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
          ), child: body),
        ),
      )),
    );
  }
}

class SourceIntro extends StatelessWidget {
  const SourceIntro({super.key, required this.title, required this.description,
    required this.icon, this.count, this.enabled, this.actions = const []});
  final String title, description;
  final IconData icon;
  final int? count, enabled;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(24),
      margin: const EdgeInsets.only(bottom: 24),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [theme.colorScheme.primary.withValues(alpha: .1), theme.colorScheme.surface]),
        border: Border.all(color: theme.colorScheme.primary.withValues(alpha: .12))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [SourceIcon(icon: icon, size: 48), const SizedBox(width: 14),
          Expanded(child: Text(title, style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800, letterSpacing: -.5)))]),
        const SizedBox(height: 14),
        Text(description, style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant, height: 1.6)),
        if (count != null) ...[const SizedBox(height: 14), Wrap(spacing: 8, runSpacing: 8,
          children: [Chip(label: Text('$count 个源'), visualDensity: VisualDensity.compact),
            if (enabled != null) Chip(label: Text('$enabled 个已启用'), visualDensity: VisualDensity.compact)])],
        if (actions.isNotEmpty) ...[const SizedBox(height: 18),
          Wrap(spacing: 10, runSpacing: 10, children: actions)],
      ]),
    );
  }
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
        final tile = ListTile(
          leading: leading,
          title: title,
          subtitle: subtitle,
          onTap: onTap,
          trailing: stackActions
              ? null
              : Row(mainAxisSize: MainAxisSize.min, children: actions),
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
  const SourceIcon({super.key, required this.icon, this.size = 40});
  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) => Container(width: size, height: size,
    decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(size * .28)),
    child: Icon(icon, size: size * .5, color: Theme.of(context).colorScheme.primary));
}
