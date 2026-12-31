import 'package:echotv/services/episode_label.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('episodeLabel', () {
    test('long release name leads with the episode number', () {
      expect(episodeLabel('凡人修仙传 (2020) 第198集 4K.mkv', 197), '第198集');
      expect(episodeLabel('凡人修仙传 (2020) 第0198集', 0), '第198集');
      expect(episodeLabel('某剧 第12集上', 11), '第12集上');
      expect(episodeLabel('某剧 第一百九十八集', 0), '第198集');
      expect(episodeLabel('某剧 第十二话', 0), '第12集');
    });

    test('season/episode and EP markers', () {
      expect(episodeLabel('Show.Name.S01E05.2160p.WEB-DL.mkv', 4), 'S01E05');
      expect(episodeLabel('某剧 EP12 1080p', 11), '第12集');
      expect(episodeLabel('某剧 E12', 11), '第12集');
      expect(episodeLabel('某剧 Ep.3', 2), '第3集');
    });

    test('bare and leading numbers', () {
      expect(episodeLabel('198 4K.mkv', 197), '第198集');
      expect(episodeLabel('198', 197), '第198集');
      expect(episodeLabel('[198] 凡人修仙传', 197), '第198集');
      expect(episodeLabel('198集', 197), '第198集');
    });

    test('trailing number after a separator', () {
      expect(episodeLabel('凡人修仙传重制版 198', 197), '第198集');
      expect(episodeLabel('凡人修仙传-198', 197), '第198集');
    });

    test('years and resolutions are not episodes', () {
      expect(episodeLabel('凡人修仙传 (2020)', 0), '1 · 凡人修仙传 (2020)');
      expect(episodeLabel('1917', 0), '1917');
      expect(episodeLabel('某电影 2160p HDR', 0), '1 · 某电影 2160p HDR');
    });

    test('short titles pass through, empty falls back to position', () {
      expect(episodeLabel('正片', 0), '正片');
      expect(episodeLabel('HD中字', 0), 'HD中字');
      expect(episodeLabel('预告', 1), '预告');
      expect(episodeLabel('', 2), '第 3 集');
      expect(episodeLabel('  ', 0), '第 1 集');
    });

    test('unextractable long titles lead with position', () {
      expect(episodeLabel('凡人修仙传重制版全集打包', 4), '5 · 凡人修仙传重制版全集打包');
    });
  });
}
