class SiteConfig {
  final String key;
  final String name;
  final String api;
  final String? detail;
  final String from;
  final bool disabled;
  final String? subscriptionId;

  SiteConfig({
    required this.key,
    required this.name,
    required this.api,
    this.detail,
    this.from = 'custom',
    this.disabled = false,
    this.subscriptionId,
  });

  Map<String, dynamic> toJson() => {
    'key': key,
    'name': name,
    'api': api,
    'detail': detail,
    'from': from,
    'disabled': disabled,
    'subscriptionId': subscriptionId,
  };

  factory SiteConfig.fromJson(Map<String, dynamic> json) {
    return SiteConfig(
      key: json['key'] ?? '',
      name: json['name'] ?? '',
      api: json['api'] ?? '',
      detail: json['detail'],
      from: json['from'] ?? 'custom',
      disabled: json['disabled'] ?? false,
      subscriptionId: json['subscriptionId'],
    );
  }
}

class PlayGroup {
  final String name;
  final List<String> urls;
  final List<String> titles;

  PlayGroup({required this.name, required this.urls, required this.titles});
}

class VideoDetail {
  final String id;
  final String title;
  final String poster;
  final List<PlayGroup> playGroups;
  final String source;
  final String sourceName;
  final String? year;
  final String? desc;
  final String? typeName;
  final bool isTvBox;
  final bool isCatPaw;
  final bool isHiker;
  final bool isWebSource;
  final SiteConfig? cmsSite;

  bool get needsSourceDetail => isTvBox || isCatPaw || isHiker || isWebSource;
  String get sourceIdentity {
    if (isCatPaw) return 'catpaw:$source';
    if (isHiker) return 'hiker:$source';
    if (isTvBox) return 'tvbox:$source';
    if (isWebSource) return 'web:$source';
    return 'cms:${cmsSite?.api ?? source}';
  }

  VideoDetail({
    required this.id,
    required this.title,
    required this.poster,
    required this.playGroups,
    required this.source,
    required this.sourceName,
    this.year,
    this.desc,
    this.typeName,
    this.isTvBox = false,
    this.isCatPaw = false,
    this.isHiker = false,
    this.isWebSource = false,
    this.cmsSite,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VideoDetail &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          sourceIdentity == other.sourceIdentity;

  @override
  int get hashCode => Object.hash(id, sourceIdentity);
}

// ... CustomCategory, PlayRecord, Favorite 保持不变 ...
class CustomCategory {
  final String? name;
  final String type; 
  final String query;
  final String from;
  final bool disabled;
  final String? subscriptionId;

  CustomCategory({this.name, required this.type, required this.query, this.from = 'custom', this.disabled = false, this.subscriptionId});
  Map<String, dynamic> toJson() => {'name': name, 'type': type, 'query': query, 'from': from, 'disabled': disabled, 'subscriptionId': subscriptionId};
  factory CustomCategory.fromJson(Map<String, dynamic> json) => CustomCategory(name: json['name'], type: json['type'] ?? 'movie', query: json['query'] ?? '', from: json['from'] ?? 'custom', disabled: json['disabled'] ?? false, subscriptionId: json['subscriptionId']);
}

class PlayRecord {
  final String title;
  final String sourceName;
  final String cover;
  final String year;
  final int index;
  final int totalEpisodes;
  final int playTime;
  final int totalTime;
  final int saveTime;
  final String searchTitle;
  final String? doubanId;
  PlayRecord({required this.title, required this.sourceName, required this.cover, required this.year, required this.index, required this.totalEpisodes, required this.playTime, required this.totalTime, required this.saveTime, required this.searchTitle, this.doubanId});
  Map<String, dynamic> toJson() => {'title': title, 'source_name': sourceName, 'cover': cover, 'year': year, 'index': index, 'total_episodes': totalEpisodes, 'play_time': playTime, 'total_time': totalTime, 'save_time': saveTime, 'search_title': searchTitle, 'douban_id': doubanId};
  factory PlayRecord.fromJson(Map<String, dynamic> json) => PlayRecord(title: json['title'] ?? '', sourceName: json['source_name'] ?? '', cover: json['cover'] ?? '', year: json['year'] ?? '', index: json['index'] ?? 0, totalEpisodes: json['total_episodes'] ?? 0, playTime: json['play_time'] ?? 0, totalTime: json['total_time'] ?? 0, saveTime: json['save_time'] ?? 0, searchTitle: json['search_title'] ?? '', doubanId: json['douban_id']);
}

class SkipConfig {
  final bool enable;
  final int introTime;
  final int outroTime;

  const SkipConfig({
    this.enable = false,
    this.introTime = 0,
    this.outroTime = 0,
  });

  Map<String, dynamic> toJson() => {
    'enable': enable,
    'intro_time': introTime,
    'outro_time': outroTime,
  };

  factory SkipConfig.fromJson(Map<String, dynamic> json) => SkipConfig(
    enable: json['enable'] ?? false,
    introTime: json['intro_time'] ?? 0,
    outroTime: json['outro_time'] ?? 0,
  );
}

/// One home-screen favorite (Jason 1.1.63). Legacy entries (detail
/// page, pre-1.1.63) only carry title/cover/year and [origin] 'vod';
/// they keep working unchanged. New entries add [kind] (vod /
/// webdav / emby / tvbox / catpaw / hiker / web / iduanju),
/// [sourceId] (the configured source/server/plugin id), [itemId]
/// (folder URL, Emby item id, source video id, ...) and a small
/// string [payload] with reopen hints (Emby type, douban id...).
/// Credentials and signed URLs are never stored here.
class Favorite {
  final String title;
  final String sourceName;
  final String cover;
  final String year;
  final int totalEpisodes;
  final int saveTime;
  final String searchTitle;
  final String origin;
  final String kind;
  final String sourceId;
  final String itemId;
  final Map<String, String> payload;

  Favorite({
    required this.title,
    required this.sourceName,
    required this.cover,
    required this.year,
    required this.totalEpisodes,
    required this.saveTime,
    required this.searchTitle,
    this.origin = 'vod',
    String? kind,
    this.sourceId = '',
    this.itemId = '',
    this.payload = const {},
  }) : kind = kind ?? origin;

  /// Stable identity for toggle/remove. Aggregated VOD favorites
  /// (and legacy ones) key by title, matching play history;
  /// source favorites key by source + item so two drives can hold
  /// a same-named series independently.
  String get identity => itemId.isEmpty
      ? '$kind||$searchTitle'
      : '$kind|$sourceId|$itemId';

  Favorite copyWith({int? saveTime, int? totalEpisodes, String? cover}) =>
      Favorite(
        title: title,
        sourceName: sourceName,
        cover: cover ?? this.cover,
        year: year,
        totalEpisodes: totalEpisodes ?? this.totalEpisodes,
        saveTime: saveTime ?? this.saveTime,
        searchTitle: searchTitle,
        origin: origin,
        kind: kind,
        sourceId: sourceId,
        itemId: itemId,
        payload: payload,
      );

  Map<String, dynamic> toJson() => {
    'title': title,
    'source_name': sourceName,
    'cover': cover,
    'year': year,
    'total_episodes': totalEpisodes,
    'save_time': saveTime,
    'search_title': searchTitle,
    'origin': origin,
    'kind': kind,
    'source_id': sourceId,
    'item_id': itemId,
    'payload': payload,
  };

  factory Favorite.fromJson(Map<String, dynamic> json) {
    String text(Object? value) => value?.toString() ?? '';
    int number(Object? value) =>
        value is num ? value.toInt() : int.tryParse(text(value)) ?? 0;
    final rawPayload = json['payload'];
    return Favorite(
      title: text(json['title']),
      sourceName: text(json['source_name']),
      cover: text(json['cover']),
      year: text(json['year']),
      totalEpisodes: number(json['total_episodes']),
      saveTime: number(json['save_time']),
      searchTitle: text(json['search_title']).isEmpty
          ? text(json['title'])
          : text(json['search_title']),
      origin: text(json['origin']).isEmpty ? 'vod' : text(json['origin']),
      kind: text(json['kind']).isEmpty ? null : text(json['kind']),
      sourceId: text(json['source_id']),
      itemId: text(json['item_id']),
      payload: rawPayload is Map
          ? {
              for (final entry in rawPayload.entries)
                entry.key.toString(): entry.value?.toString() ?? '',
            }
          : const {},
    );
  }
}
