import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/widgets/edit_dialog.dart';
import 'package:echotv/widgets/qr_input_panel.dart';
import 'package:echotv/widgets/remote_action.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app({
  required bool tv,
  required TargetPlatform platform,
  required Widget child,
}) {
  return ProviderScope(
    key: ValueKey('scope-$tv-$platform'),
    overrides: [androidTvProvider.overrideWith((ref) => tv)],
    child: MaterialApp(
      key: ValueKey('app-$tv-$platform'),
      theme: ThemeData(platform: platform),
      home: Scaffold(body: child),
    ),
  );
}

void _tvViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('traversal policy: geometric on TV, reading order elsewhere',
      (tester) async {
    _tvViewport(tester);
    await tester.pumpWidget(_app(
      tv: true,
      platform: TargetPlatform.android,
      child: const TvFocusTraversalGroup(child: Text('x')),
    ));
    await tester.pump();
    var group = tester.widget<FocusTraversalGroup>(
      find.descendant(
        of: find.byType(TvFocusTraversalGroup),
        matching: find.byType(FocusTraversalGroup),
      ),
    );
    expect(group.policy, isA<GeometricDirectionalTraversalPolicy>());

    await tester.pumpWidget(_app(
      tv: false,
      platform: TargetPlatform.windows,
      child: const TvFocusTraversalGroup(child: Text('x')),
    ));
    await tester.pump();
    group = tester.widget<FocusTraversalGroup>(
      find.descendant(
        of: find.byType(TvFocusTraversalGroup),
        matching: find.byType(FocusTraversalGroup),
      ),
    );
    expect(group.policy, isA<ReadingOrderTraversalPolicy>());
    expect(group.policy, isNot(isA<GeometricDirectionalTraversalPolicy>()));
  });

  testWidgets('focus ring: blue on TV, monochrome on Windows',
      (tester) async {
    _tvViewport(tester);
    Future<Color?> ringColor(bool tv, TargetPlatform platform) async {
      await tester.pumpWidget(_app(
        tv: tv,
        platform: platform,
        child: RemoteAction(
          autofocus: true,
          onActivate: () {},
          child: const SizedBox(width: 100, height: 40, child: Text('卡片')),
        ),
      ));
      await tester.pump();
      // A keyboard event puts focus highlight into traditional mode.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final box = tester.widget<DecoratedBox>(find.byType(DecoratedBox));
      return (box.decoration as BoxDecoration).border?.top.color;
    }

    expect(await ringColor(true, TargetPlatform.android),
        RemoteAction.focusBorderColor);
    final windows = await ringColor(false, TargetPlatform.windows);
    expect(windows, isNot(RemoteAction.focusBorderColor));
  });

  testWidgets('QR panel hidden on iOS, shown on Windows', (tester) async {
    Widget panel() => QrInputPanel(
          title: '添加订阅',
          fields: const [],
          onSubmit: (_) async => null,
          onSuccess: () {},
        );
    await tester.pumpWidget(_app(
      tv: false,
      platform: TargetPlatform.iOS,
      child: panel(),
    ));
    await tester.pump();
    expect(find.byIcon(Icons.qr_code_2), findsNothing);
    expect(find.textContaining('手机扫码输入'), findsNothing);

    await tester.pumpWidget(_app(
      tv: false,
      platform: TargetPlatform.windows,
      child: panel(),
    ));
    await tester.pump();
    expect(find.textContaining('手机扫码输入'), findsOneWidget);
    // Let the LAN session start/fail and dispose cleanly.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('EditDialog first focus: never the field (keyboard pop)',
      (tester) async {
    _tvViewport(tester);
    Widget dialog() => EditDialog(
          title: const Text('添加'),
          content: const TextField(decoration: InputDecoration(labelText: '名称')),
          actions: [
            TextButton(onPressed: () {}, child: const Text('取消')),
          ],
        );

    await tester.pumpWidget(_app(
      tv: false,
      platform: TargetPlatform.iOS,
      child: dialog(),
    ));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    var editable = tester.state<EditableTextState>(find.byType(EditableText));
    expect(editable.widget.focusNode.hasFocus, isFalse,
        reason: 'iOS must not pop the keyboard uninvited');

    await tester.pumpWidget(_app(
      tv: true,
      platform: TargetPlatform.android,
      child: dialog(),
    ));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    editable = tester.state<EditableTextState>(find.byType(EditableText));
    expect(editable.widget.focusNode.hasFocus, isFalse,
        reason: 'TV first focus must not pop the keyboard / trap D-pad');
    expect(
        Focus.of(tester.element(find.text('取消'))).hasPrimaryFocus, isTrue,
        reason: 'TV remote starting focus lands on a non-text control');
  });
}
