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

  factory DoubanSubject.fromJson(Map<String, dynamic> json) {
    final picture = json['pic'];
    final rating = json['rating'];
    return DoubanSubject(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      rate: json['rate']?.toString() ?? (rating is Map ? rating['value']?.toString() : null) ?? '0.0',
      cover: (json['cover'] ?? (picture is Map ? picture['normal'] ?? picture['large'] : null))?.toString() ?? '',
      url: json['url']?.toString(),
      year: json['year']?.toString(),
      description: (json['description'] ?? json['intro'])?.toString(),
    );
  }
}
