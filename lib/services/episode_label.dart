/// Short label for episode chips/pickers.
///
/// Collection and WebDAV titles are often the full release name
/// ("凡人修仙传 (2020) 第198集 4K.mkv"), so a fixed-width chip truncates
/// before the episode number and every chip looks identical. Extract the
/// episode marker and lead with it; fall back to the 1-based position plus
/// the (truncated by the UI) name so chips stay distinguishable.
library;

final _extension = RegExp(
  r'\.(mkv|mp4|avi|mov|wmv|flv|ts|m2ts|mts|webm|rmvb|mpg|mpeg|3gp|m4v|iso)$',
  caseSensitive: false,
);

/// 第198集 / 第 12 话 / 第3期上 — Arabic numerals, optional part suffix.
final _chineseEpisode = RegExp(r'第\s*(\d{1,4})\s*[集话期回]([上中下])?');

/// 第一百九十八集 — Chinese numerals.
final _chineseNumeralEpisode = RegExp(
  r'第([零一二三四五六七八九十百千两]{1,8})[集话期回]([上中下])?',
);

/// S01E05 / s1e5.
final _seasonEpisode = RegExp(r'[Ss](\d{1,2})[Ee](\d{1,4})');

/// EP12 / Ep.12 / E12 — must not be glued to other letters (e.g. "HEVC").
final _epEpisode = RegExp(r'(?<![A-Za-z])[Ee][Pp]?\.?\s*(\d{1,4})(?!\d)');

/// Leading number: "198", "198 4K", "[198] xxx", "198. xxx", "198集".
final _leadingNumber = RegExp(r'^\[?(\d{1,4})\]?(?:\s|[._\-集]|$)');

/// Trailing number after a separator: "凡人修仙传 198", "xxx-198", "xxx_198".
final _trailingNumber = RegExp(r'[\s._\-](\d{1,4})(?:\s|$|集)');

/// Numbers that are years or resolutions, never episode numbers.
bool _isYearOrQuality(int value) =>
    (value >= 1900 && value <= 2099) ||
    const {480, 720, 1080, 1440, 2160, 4320}.contains(value);

int? _parseChineseNumeral(String text) {
  const digits = {
    '零': 0, '一': 1, '二': 2, '两': 2, '三': 3, '四': 4,
    '五': 5, '六': 6, '七': 7, '八': 8, '九': 9,
  };
  const units = {'十': 10, '百': 100, '千': 1000};
  var total = 0;
  var current = 0;
  var seen = false;
  for (final char in text.split('')) {
    if (digits.containsKey(char)) {
      current = digits[char]!;
      seen = true;
    } else if (units.containsKey(char)) {
      total += (current == 0 ? 1 : current) * units[char]!;
      current = 0;
      seen = true;
    } else {
      return null;
    }
  }
  final value = total + current;
  return seen && value > 0 ? value : null;
}

/// [index] is the 0-based position in the episode list, used only for the
/// fallback label. Short titles (正片 / 预告 / HD中字) pass through as-is.
String episodeLabel(String title, int index) {
  final name = title.trim().replaceFirst(_extension, '').trim();
  if (name.isEmpty) return '第 ${index + 1} 集';

  final chinese = _chineseEpisode.firstMatch(name);
  if (chinese != null) {
    final part = chinese.group(2) ?? '';
    return '第${int.parse(chinese.group(1)!)}集$part';
  }
  final numeral = _chineseNumeralEpisode.firstMatch(name);
  if (numeral != null) {
    final value = _parseChineseNumeral(numeral.group(1)!);
    if (value != null) return '第$value集${numeral.group(2) ?? ''}';
  }
  final season = _seasonEpisode.firstMatch(name);
  if (season != null) {
    final s = int.parse(season.group(1)!).toString().padLeft(2, '0');
    final e = int.parse(season.group(2)!).toString().padLeft(2, '0');
    return 'S${s}E$e';
  }
  final ep = _epEpisode.firstMatch(name);
  if (ep != null) {
    final value = int.parse(ep.group(1)!);
    if (!_isYearOrQuality(value)) return '第$value集';
  }
  final leading = _leadingNumber.firstMatch(name);
  if (leading != null) {
    final value = int.parse(leading.group(1)!);
    if (!_isYearOrQuality(value)) return '第$value集';
  }
  // Short names are already unambiguous; keep them untouched.
  if (name.length <= 8) return name;
  final trailing = _trailingNumber.allMatches(name).lastOrNull;
  if (trailing != null) {
    final value = int.parse(trailing.group(1)!);
    if (!_isYearOrQuality(value)) return '第$value集';
  }
  return '${index + 1} · $name';
}
