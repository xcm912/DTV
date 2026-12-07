import 'package:echotv/pages/iduanju.dart';
import 'package:echotv/services/iduanju_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('iDuanJu music opens playlists and resolves tracks by song ID', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fixture = _MusicFixture();
    await tester.pumpWidget(ProviderScope(
      overrides: [iduanjuServiceProvider.overrideWithValue(fixture)],
      child: const MaterialApp(home: IduanJuSourcesPage()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('音乐协议测试'));
    await tester.pumpAndSettle();
    expect(find.text('排行榜'), findsOneWidget);
    expect(find.text('公开歌单'), findsOneWidget);
    expect(fixture.actions, ['playlists']);

    await tester.tap(find.text('公开歌单'));
    await tester.pumpAndSettle();
    expect(find.text('测试单曲'), findsOneWidget);
    await tester.tap(find.text('测试单曲'));
    await tester.pumpAndSettle();
    expect(fixture.actions, ['playlists', 'playlistDetail', 'play']);
    expect(fixture.trackId, 'song-mid');
    expect(find.textContaining('该歌曲当前没有可用的播放地址'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _MusicFixture extends IduanJuService {
  final actions = <String>[];
  Object? trackId;

  @override
  Future<List<IduanJuPlugin>> plugins() async => [
    IduanJuPlugin({
      'id': 'com.example.music', 'type': 'music', 'name': '音乐协议测试',
      'version': '1.0.0', 'capabilities': ['playlists', 'playlistDetail', 'charts', 'search', 'play'],
    }, ''),
  ];

  @override
  Future<IduanJuObject> call(IduanJuPlugin plugin, String action,
      [IduanJuObject args = const {}]) async {
    actions.add(action);
    switch (action) {
      case 'playlists': return {'items': [{'id': 'p1', 'name': '公开歌单'}]};
      case 'playlistDetail':
        expect(args['id'], 'p1');
        return {'tracks': [{'id': 'song-mid', 'title': '测试单曲', 'artist': '示例歌手'}]};
      case 'play':
        trackId = args['id'];
        return {};
      default: throw StateError('unexpected action $action');
    }
  }
}
