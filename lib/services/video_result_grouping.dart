import '../models/site.dart';

class VideoResultGrouping {
  static String sourceKey(VideoDetail video) => video.sourceIdentity;

  static Map<String, List<VideoDetail>> bySource(Iterable<VideoDetail> results) {
    final groups = <String, List<VideoDetail>>{};
    final seen = <VideoDetail>{};
    for (final video in results) {
      // Set membership, not List.contains: aggregates reach
      // 800+ versions and grouping runs on every publish and
      // rebuild (Jason 1.1.88: 搜索/进详情卡).
      if (!seen.add(video)) continue;
      groups.putIfAbsent(sourceKey(video), () => []).add(video);
    }
    return groups;
  }

  static Map<String, List<VideoDetail>> byTitle(Iterable<VideoDetail> results) {
    final items = results.toList();
    String title(VideoDetail video) => video.title.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    String year(VideoDetail video) => video.year?.trim() ?? '';
    final years = <String, Set<String>>{};
    for (final video in items) {
      if (year(video).isNotEmpty) years.putIfAbsent(title(video), () => {}).add(year(video));
    }
    final groups = <String, List<VideoDetail>>{};
    final seen = <VideoDetail>{};
    for (final video in items) {
      if (!seen.add(video)) continue;
      final known = years[title(video)];
      final release = year(video).isNotEmpty ? year(video)
        : known?.length == 1 ? known!.single : '';
      groups.putIfAbsent('${title(video)}|$release', () => []).add(video);
    }
    return groups;
  }
}
