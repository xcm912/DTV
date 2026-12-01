import 'package:flutter/material.dart';

import '../models/site.dart';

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
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < lines.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(
                  lines[i].name.isEmpty ? '线路 ${i + 1}' : lines[i].name,
                ),
                selected: i == selected,
                onSelected: (selected) {
                  if (selected) onSelected(i);
                },
              ),
            ),
        ],
      ),
    );
  }
}
