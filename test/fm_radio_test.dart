import 'package:echotv/services/fm_radio_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseFmPlaylist JSON (iPlayr shape)', () {
    test('title + data[{name,logo,url}]', () {
      final stations = parseFmPlaylist(
        '{"uuid":"x","title":"CN radio","data":['
        '{"name":"浙江交通之声","logo":"https://a/logo.jpg","url":"https://a/fm.m3u8"},'
        '{"name":"经典FM","logo":"https://a/tw.png","url":"http://a/live.mp3"}]}',
      );
      expect(stations.length, 2);
      expect(stations.first.name, '浙江交通之声');
      expect(stations.first.logo, 'https://a/logo.jpg');
      expect(stations.last.url, 'http://a/live.mp3');
    });

    test('aliases, nested groups and dedupe', () {
      final stations = parseFmPlaylist(
        '{"data":[{"name":"新闻","channels":['
        '{"title":"台一","icon":"/1.png","stream":"https://a/1.mp3"},'
        '{"title":"台一","icon":"/1.png","stream":"https://a/1.mp3"}]}]}',
        sourceUrl: Uri.parse('https://host/fm/list.json'),
      );
      expect(stations.length, 1);
      expect(stations.single.group, '新闻');
      expect(stations.single.logo, 'https://host/1.png');
    });

    test('root list with group field', () {
      final stations = parseFmPlaylist(
        '[{"name":"A","url":"https://a/1","group":"音乐"},'
        '{"name":"B","url":"https://a/2","category":"新闻"}]',
      );
      expect(stations.map((s) => s.group), ['音乐', '新闻']);
    });
  });

  group('parseFmPlaylist m3u', () {
    test('EXTINF logo/group/name', () {
      final stations = parseFmPlaylist(
        '#EXTM3U\n'
        '#EXTINF:-1 tvg-logo="https://a/l.png" group-title="央广",中国之声\n'
        'https://a/cnr.m3u8\n'
        '#EXTINF:-1,音乐之声\n'
        'http://a/music.mp3\n',
      );
      expect(stations.length, 2);
      expect(stations.first.name, '中国之声');
      expect(stations.first.logo, 'https://a/l.png');
      expect(stations.first.group, '央广');
      expect(stations.last.group, isNull);
    });

    test('plain genre text list', () {
      final stations = parseFmPlaylist(
        '浙江,#genre#\n浙江交通之声,https://a/fm.m3u8\n',
      );
      expect(stations.single.group, '浙江');
      expect(stations.single.name, '浙江交通之声');
    });

    test('empty and garbage yield no stations', () {
      expect(parseFmPlaylist(''), isEmpty);
      expect(parseFmPlaylist('{"data":[]}'), isEmpty);
    });
  });

  group('parseFmSubscriptionUrl', () {
    test('encodes Chinese path and adds scheme', () {
      final uri = parseFmSubscriptionUrl('tv.441888.xyz/DD/iplayr/FM/国内电台.json');
      expect(uri.scheme, 'https');
      expect(uri.path, contains('%E5%9B%BD%E5%86%85'));
    });

    test('rejects empty', () {
      expect(() => parseFmSubscriptionUrl('  '), throwsFormatException);
    });
  });
}
