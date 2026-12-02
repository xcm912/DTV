class LiveChannel {
  final String name;
  final String url;
  final String? group;
  final String? logo;
  final String? epgId;
  final Map<String, String> requestHeaders;
  String get guideKey => epgId ?? name;

  LiveChannel({
    required this.name,
    required this.url,
    this.group,
    this.logo,
    this.epgId,
    this.requestHeaders = const {},
  });
}

class LiveSource {
  final String key;

  final String name;

  final String url;

  final String? ua;

  final String? referer;

  final String? epg;

  final String from;

  final bool disabled;

  final String? subscriptionId;

  LiveSource({
    required this.key,

    required this.name,

    required this.url,

    this.ua,

    this.referer,

    this.epg,

    this.from = 'custom',

    this.disabled = false,

    this.subscriptionId,
  });

  Map<String, dynamic> toJson() => {
    'key': key,

    'name': name,

    'api':
        url, // Note: original code used 'url' in toJson but factory used 'url' or 'api'

    'url': url,

    'ua': ua,

    'referer': referer,

    'epg': epg,

    'from': from,

    'disabled': disabled,

    'subscriptionId': subscriptionId,
  };

  factory LiveSource.fromJson(Map<String, dynamic> json) {
    return LiveSource(
      key: json['key'] ?? (json['url'] ?? json['api'] ?? ''),

      name: json['name'] ?? '',

      url: json['url'] ?? json['api'] ?? '',

      ua: json['ua'] ?? json['userAgent'],

      referer: json['referer'] ?? json['referrer'],

      epg: json['epg'],

      from: json['from'] ?? 'custom',

      disabled: json['disabled'] ?? false,

      subscriptionId: json['subscriptionId'],
    );
  }

  Map<String, String> get requestHeaders => {
    if (_header(ua) case final value?) 'user-agent': value,
    if (_header(referer) case final value?) 'referer': value,
  };

  static String? _header(String? raw) {
    final value = raw?.trim();
    return value == null || value.isEmpty || value.contains(RegExp(r'[\r\n]'))
        ? null
        : value;
  }
}

class LiveProgramme {
  const LiveProgramme(this.title, this.start, this.stop);

  final String title;
  final DateTime start;
  final DateTime stop;

  bool isOnAir(DateTime now) => !now.isBefore(start) && now.isBefore(stop);
}
