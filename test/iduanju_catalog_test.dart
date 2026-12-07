import 'package:echotv/pages/iduanju.dart';
import 'package:echotv/services/iduanju_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('plugin fills its home from the catalog and follows the next cursor', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fixture = _CatalogFixture();
    await tester.pumpWidget(ProviderScope(
      overrides: [iduanjuServiceProvider.overrideWithValue(fixture)],
      child: const MaterialApp(home: IduanJuSourcesPage()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分页测试站源'));
    await tester.pumpAndSettle();
    expect(fixture.calls, ['home:1:', 'category:1:', 'category:2:later']);
    expect(find.text('首页第 1 项'), findsOneWidget);

    final scrollable = find.byType(Scrollable).first;
    final more = find.text('加载更多');
    await tester.scrollUntilVisible(more, 450, scrollable: scrollable);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(fixture.calls.last, 'category:3:last');
    expect(find.text('加载更多'), findsNothing);
    await tester.scrollUntilVisible(find.text('目录第 35 项'), 310, scrollable: scrollable);
    expect(find.text('目录第 35 项'), findsOneWidget);
  });
}

class _CatalogFixture extends IduanJuService {
  final calls = <String>[];

  @override
  Future<List<IduanJuPlugin>> plugins() async => [
    IduanJuPlugin({
      'id': 'com.example.catalog', 'type': 'video', 'name': '分页测试站源',
      'version': '1.0.0', 'capabilities': ['home', 'category', 'detail'],
    }, ''),
  ];

  @override
  Future<IduanJuObject> call(IduanJuPlugin plugin, String action,
      [IduanJuObject args = const {}]) async {
    calls.add('$action:${args['page']}:${args['cursor'] ?? ''}');
    expect(args['limit'], 30);
    List<IduanJuObject> items(int from, int to, String prefix) => [
      for (var i = from; i <= to; i++) {'id': 'item-$i', 'title': '$prefix第 $i 项'},
    ];
    if (action == 'home') {
      return {'items': items(1, 4, '首页'), 'categories': [{'id': 'main', 'name': '目录'}]};
    }
    expect(args['id'], 'main');
    return switch (args['page']) {
      1 => {'items': items(3, 18, '目录'), 'nextCursor': 'later'},
      2 => {'items': items(17, 34, '目录'), 'nextCursor': 'last'},
      _ => {'items': items(34, 35, '目录'), 'hasMore': false},
    };
  }
}
