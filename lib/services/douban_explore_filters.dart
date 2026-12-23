/// Filter definitions and preset mapping for the Douban explore pages.
///
/// The recommend endpoint (`/rexxar/api/v2/{movie,tv}/recommend`) takes a
/// comma-separated `tags` list plus a `selected_categories` JSON object and
/// a `sort` code: T = 综合/标记最多, U = 热度/近期热门, S = 评分最高,
/// R = 最近上映. Genre/region/year values below are the tag strings Douban
/// itself uses in its classification UI (e.g. 年代 uses `2010年代`,
/// `90年代`, `更早` for decades).
class DoubanExploreFilters {
  DoubanExploreFilters._();

  /// Items requested per page. Pagination follows the returned row count,
  /// so a server-side cap below this would still page correctly.
  static const int pageCount = 30;

  static const List<String> genres = [
    '剧情',
    '喜剧',
    '爱情',
    '动作',
    '科幻',
    '悬疑',
    '犯罪',
    '惊悚',
    '恐怖',
    '奇幻',
    '冒险',
    '战争',
    '历史',
    '传记',
    '歌舞',
    '音乐',
    '武侠',
    '古装',
    '西部',
    '灾难',
    '家庭',
    '儿童',
    '动画',
    '纪录片',
    '短片',
  ];

  /// Extra genre tags that only make sense for variety shows.
  static const List<String> showGenres = ['真人秀', '脱口秀', '选秀', '访谈'];

  static const List<String> regions = [
    '华语',
    '欧美',
    '中国大陆',
    '中国香港',
    '中国台湾',
    '美国',
    '英国',
    '法国',
    '德国',
    '意大利',
    '西班牙',
    '日本',
    '韩国',
    '印度',
    '泰国',
    '俄罗斯',
    '加拿大',
    '澳大利亚',
    '爱尔兰',
    '瑞典',
    '丹麦',
    '巴西',
    '墨西哥',
    '伊朗',
  ];

  /// Sort code -> label, in display order.
  static const Map<String, String> sortOptions = {
    'T': '综合',
    'U': '热度',
    'S': '评分',
    'R': '最新',
  };

  /// Year/decade tag values: every year from [currentYear] back to 2000,
  /// then decade buckets in Douban's own format.
  static List<String> yearValues({int? currentYear}) {
    final now = currentYear ?? DateTime.now().year;
    return [
      for (var year = now; year >= 2000; year--) '$year',
      '90年代',
      '80年代',
      '70年代',
      '60年代',
      '更早',
    ];
  }

  /// Primary preset chips per explore type: (label, value).
  static List<(String, String)> primaryOptions(String type) {
    switch (type) {
      case 'movie':
        return const [
          ('全部', '全部'),
          ('热门', '热门'),
          ('最新', '最新'),
          ('高分', '豆瓣高分'),
          ('冷门', '冷门佳片'),
        ];
      case 'tv':
      case 'show':
        return const [('全部', '全部'), ('热门', '热门'), ('最新', '最新'), ('高分', '高分')];
      case 'anime':
        return const [('番剧', '番剧'), ('剧场版', '剧场版')];
      default:
        return const [];
    }
  }

  static String defaultPrimary(String type) => type == 'anime' ? '番剧' : '热门';

  static const Map<String, String> defaultSelections = {
    'type': 'all',
    'region': 'all',
    'year': 'all',
    'sort': 'T',
  };

  /// Builds the recommend request for a preset plus the four filter
  /// dimensions. [multi] holds type/region/year/sort selections ('all'
  /// means unset; sort 'T' means "use the preset's sort").
  ///
  /// Presets map to sort codes (热门=U, 最新=R, 高分=S) so they compose
  /// with genre/region/year tags instead of replacing them. The classic
  /// 豆瓣高分/冷门佳片 label tags are only sent when no other tag filter
  /// is active; combined with genre/region/year they risk empty lists,
  /// so the preset degrades to its sort code alone.
  static ({String kind, Map<String, String> filters}) recommendRequest({
    required String type,
    required String primary,
    required Map<String, String> multi,
  }) {
    final filters = <String, String>{};
    var kind = type == 'movie' ? 'movie' : 'tv';

    switch (type) {
      case 'tv':
        filters['format'] = '电视剧';
      case 'show':
        filters['format'] = '综艺';
      case 'anime':
        filters['category'] = '动画';
        if (primary == '番剧') {
          filters['format'] = '电视剧';
        } else {
          kind = 'movie';
        }
    }

    final genre = multi['type'];
    final region = multi['region'];
    final year = multi['year'];
    if (genre != null && genre != 'all') filters['type'] = genre;
    if (region != null && region != 'all') filters['region'] = region;
    if (year != null && year != 'all') filters['year'] = year;

    var presetSort = 'T';
    String? label;
    switch (primary) {
      case '热门':
        presetSort = 'U';
      case '最新':
        presetSort = 'R';
      case '豆瓣高分':
        presetSort = 'S';
        label = '豆瓣高分';
      case '冷门佳片':
        label = '冷门佳片';
      case '高分':
        presetSort = 'S';
    }
    final hasTagFilter =
        filters.containsKey('type') ||
        filters.containsKey('region') ||
        filters.containsKey('year');
    if (label != null && !hasTagFilter) filters['label'] = label;

    final userSort = multi['sort'];
    filters['sort'] = (userSort != null && userSort != 'T')
        ? userSort
        : presetSort;

    return (kind: kind, filters: filters);
  }
}
