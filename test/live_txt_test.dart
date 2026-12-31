import 'package:charset/charset.dart';
import 'package:echotv/services/live_service.dart';
import 'package:echotv/widgets/tv_live_overlay.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final base = Uri.parse('https://example.com/live/list.txt');

  group('TXT 直播格式', () {
    test('分组 + 频道 + 同名多行线路', () {
      final channels = LiveService.parseLiveChannels('''
央视,#genre#
CCTV-1,http://a.example.com/cctv1.m3u8
CCTV-1,http://b.example.com/cctv1.m3u8
CCTV-2,http://a.example.com/cctv2.m3u8
卫视,#genre#
湖南卫视,http://a.example.com/hunan.m3u8
''', base);
      expect(channels, hasLength(4));
      expect(channels[0].name, 'CCTV-1');
      expect(channels[0].group, '央视');
      expect(channels[3].group, '卫视');
      // Same-name rows are alternate lines, like M3U duplicates.
      expect(uniqueLiveChannels(channels).map((c) => c.name), [
        'CCTV-1',
        'CCTV-2',
        '湖南卫视',
      ]);
      expect(liveLineIndices(channels, channels.first), [0, 1]);
      final groups = buildTvLiveGroups(
        channels: channels,
        current: channels.first,
        guide: const {},
        favoriteNames: const {},
      );
      expect(groups.map((g) => g.name), containsAll(['央视', '卫视']));
    });

    test('# 分隔多地址、全角逗号、无分组纯列表', () {
      final channels = LiveService.parseLiveChannels('''
CCTV-1,http://a.example.com/1.m3u8#http://b.example.com/1.m3u8#https://c.example.com/1.m3u8
CCTV-2，http://a.example.com/2.m3u8
''', base);
      expect(channels, hasLength(4));
      expect(channels.where((c) => c.name == 'CCTV-1'), hasLength(3));
      expect(channels.last.name, 'CCTV-2');
      expect(channels.every((c) => c.group == null), isTrue);
    });

    test('注释/空行/垃圾行容错，去重，rtsp 保留', () {
      final channels = LiveService.parseLiveChannels('''

# 这是注释
// 也是注释
没有逗号的垃圾行
坏行,不是地址
,http://a.example.com/noname.m3u8
CCTV-1,http://a.example.com/1.m3u8
CCTV-1,http://a.example.com/1.m3u8
监控,rtsp://192.168.1.10/stream1
''', base);
      expect(channels.map((c) => c.name), ['CCTV-1', '监控']);
    });

    test('管道请求头与 m3u 行为一致', () {
      final channels = LiveService.parseLiveChannels(
        'CCTV-1,http://a.example.com/1.m3u8|User-Agent=DTVTest&Referer=https://ref.example.com/\n',
        base,
      );
      expect(channels.single.requestHeaders['user-agent'], 'DTVTest');
      expect(
        channels.single.requestHeaders['referer'],
        'https://ref.example.com/',
      );
    });

    test('内容嗅探：无后缀链接的 txt 与 m3u 都能识别', () {
      final txt = LiveService.parseLiveChannels(
        'CCTV-1,http://a.example.com/1.m3u8\n',
        Uri.parse('https://example.com/api/live?id=9'),
      );
      expect(txt.single.name, 'CCTV-1');
      final m3u = LiveService.parseLiveChannels(
        '#EXTM3U\n#EXTINF:-1 group-title="央视",CCTV-1\nhttp://a.example.com/1.m3u8\n',
        base,
      );
      expect(m3u.single.name, 'CCTV-1');
      expect(m3u.single.group, '央视');
    });

    test('GBK 编码 txt 解码后可解析', () {
      const text = '央视,#genre#\nCCTV-1综合,http://a.example.com/1.m3u8\n';
      final decoded = LiveService.decodeLiveContent(gbk.encode(text));
      expect(decoded, text);
      final channels = LiveService.parseLiveChannels(decoded, base);
      expect(channels.single.name, 'CCTV-1综合');
      expect(channels.single.group, '央视');
    });

    test('UTF-8 BOM 与纯垃圾内容', () {
      final decoded = LiveService.decodeLiveContent([
        0xef,
        0xbb,
        0xbf,
        ...'CCTV-1,http://a.example.com/1.m3u8'.codeUnits,
      ]);
      expect(LiveService.parseLiveChannels(decoded, base), hasLength(1));
      expect(
        LiveService.parseLiveChannels('<html>404</html>', base),
        isEmpty,
      );
      expect(LiveService.parseLiveChannels('', base), isEmpty);
    });
  });
}
