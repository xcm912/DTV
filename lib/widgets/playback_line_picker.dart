import 'package:flutter/material.dart';

import '../models/site.dart';
import 'horizontal_mouse_scroll.dart';
import 'remote_action.dart';

class PlaybackLinePicker extends StatelessWidget {
  const PlaybackLinePicker({
    super.key,
    required this.lines,
    required this.selected,
    required this.onSelected,
  });

  final List<PlayGroup> lines;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return HorizontalMouseScroll(
      builder: (context, controller) => SingleChildScrollView(
      controller: controller,
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < lines.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              // RemoteAction instead of ChoiceChip: the chip's default
              // focus tint was nearly invisible on TV.
              child: RemoteAction(
                onActivate: () => onSelected(i),
                child: GestureDetector(
                  onTap: () => onSelected(i),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: i == selected
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurface.withValues(
                                alpha: 0.05,
                              ),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        lines[i].name.isEmpty ? '线路 ${i + 1}' : lines[i].name,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: i == selected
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
            ),
        ],
      ),
      ),
    );
  }
}
