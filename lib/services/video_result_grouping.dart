import '../models/site.dart';

class VideoResultGrouping {
  static String sourceKey(VideoDetail video) =>
    '${video.isHiker ? 'hiker' : video.isTvBox ? 'tvbox' : video.isWebSource ? 'web' : 'cms'}:${video.source}';

  static Map<String, List<VideoDetail>> bySource(Iterable<VideoDetail> results) {
    final groups = <String, List<VideoDetail>>{};
    for (final video in results) {
      final items = groups.putIfAbsent(sourceKey(video), () => []);
      if (!items.contains(video)) items.add(video);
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
    for (final video in items) {
      final known = years[title(video)];
      final release = year(video).isNotEmpty ? year(video)
        : known?.length == 1 ? known!.single : '';
      final group = groups.putIfAbsent('${title(video)}|$release', () => []);
      if (!group.contains(video)) group.add(video);
    }
    return groups;
  }
}
