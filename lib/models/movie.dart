class DoubanSubject {
  final String id;
  final String title;
  final String rate;
  final String cover;
  final String? url;
  final String? year;
  final String? description;

  DoubanSubject({
    required this.id,
    required this.title,
    required this.rate,
    required this.cover,
    this.url,
    this.year,
    this.description,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'rate': rate,
        'cover': cover,
        'url': url,
        'year': year,
        'description': description,
      };

  factory DoubanSubject.fromJson(Map<String, dynamic> json) {
    final picture = json['pic'];
    final rating = json['rating'];
    return DoubanSubject(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      rate:
          json['rate']?.toString() ??
          (rating is Map ? rating['value']?.toString() : null) ??
          '0.0',
      cover:
          (json['cover'] ??
                  (picture is Map
                      ? picture['normal'] ?? picture['large']
                      : null))
              ?.toString() ??
          '',
      url: json['url']?.toString(),
      year: parseYear(json),
      description: (json['description'] ?? json['intro'])?.toString(),
    );
  }

  /// Catalog rows often omit `year` but carry it in `card_subtitle`
  /// (e.g. "2025 / 中国大陆 / 剧情") or in release-date fields.
  static String? parseYear(Map<String, dynamic> json) {
    final direct = json['year']?.toString().trim();
    if (direct != null && RegExp(r'^(19|20)\d{2}$').hasMatch(direct)) {
      return direct;
    }
    for (final key in [
      'card_subtitle',
      'subtitle',
      'pubdate',
      'release_date',
    ]) {
      final value = json[key]?.toString();
      final match = value == null
          ? null
          : RegExp(r'\b(19|20)\d{2}\b').firstMatch(value);
      if (match != null) return match.group(0);
    }
    final pubdates = json['pubdates'];
    if (pubdates is List) {
      for (final entry in pubdates) {
        final match = RegExp(r'\b(19|20)\d{2}\b').firstMatch(entry.toString());
        if (match != null) return match.group(0);
      }
    }
    return (direct == null || direct.isEmpty) ? null : direct;
  }
}
