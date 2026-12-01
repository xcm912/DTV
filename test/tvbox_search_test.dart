import 'package:echotv/services/cms_service.dart';
import 'package:echotv/services/tvbox_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'TVBox search results can be opened when search only returns IDs',
    () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(tvBoxServiceProvider);
      const source = TvBoxSource('local', '测试站源', 'source.py', true);
      final results = service.videos(source, {
        'list': [
          {'vod_id': 'opaque', 'vod_name': '演示资源'},
          {'vod_name': '无效结果'},
        ],
      });

      final batches = await container
          .read(cmsServiceProvider)
          .searchAllStream([], '演示', extraSources: [() async => results])
          .toList();
      final video = batches.single.single;
      expect(video.id, 'opaque');
      expect(video.isTvBox, isTrue);
      expect(video.playGroups, isEmpty);
    },
  );

  test('TVBox keeps every playback line and opaque episode identifier', () {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    const source = TvBoxSource('local', '测试站源', 'source.py', true);
    final video = container.read(tvBoxServiceProvider).videos(source, {
      'list': [
        {
          'vod_id': 1,
          'vod_name': '演示资源',
          'vod_play_from': r'列表一$$$列表二',
          'vod_play_url': r'第1集$opaque$token#第2集$id-2$$$正片$id-3',
        },
      ],
    }).single;

    expect(video.playGroups.map((group) => group.name), ['列表一', '列表二']);
    expect(video.playGroups.first.urls, [r'opaque$token', 'id-2']);
    expect(video.playGroups.last.urls, ['id-3']);
  });
}
