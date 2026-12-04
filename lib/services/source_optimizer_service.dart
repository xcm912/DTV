import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/site.dart';
import 'video_quality_service.dart';

final sourceOptimizerServiceProvider = Provider((ref) => SourceOptimizerService());

class SourceOptimizerService {
  Map<VideoDetail, double> scores(Map<VideoDetail, VideoQualityInfo> measurements) {
    final usable = measurements.entries.where(
      (entry) => !entry.value.hasError && entry.value.pingTime < 9999,
    );
    var fastest = 0.0;
    var lowestLatency = 9999;
    for (final entry in usable) {
      if (entry.value.speedKBps > fastest) fastest = entry.value.speedKBps;
      if (entry.value.pingTime < lowestLatency) lowestLatency = entry.value.pingTime;
    }
    return {
      for (final entry in usable)
        entry.key: fastest == 0
            ? 100 * lowestLatency / entry.value.pingTime.clamp(1, 9999)
            : 80 * entry.value.speedKBps / fastest +
                20 * lowestLatency / entry.value.pingTime.clamp(1, 9999),
    };
  }
}
