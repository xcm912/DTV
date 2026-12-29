import 'package:echotv/services/media_server_service.dart';
import 'package:echotv/services/player_kernel.dart';
import 'package:echotv/widgets/dav_audio_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

DavEntry track(String name) =>
    DavEntry(name: name, href: 'http://127.0.0.1:9/$name', isDirectory: false);

void main() {
  setUp(() {
    PlayerKernelStore.resetForTest();
    DavAudioPlayerController.instance.resetForTest();
  });
  tearDown(() => DavAudioPlayerController.instance.resetForTest());

  test('common and exotic audio extensions are recognised as music', () {
    for (final name in [
      'a.mp3',
      'b.flac',
      'c.m4a',
      'd.aac',
      'e.wav',
      'f.ogg',
      'g.opus',
      'h.ape',
      'i.wma',
      'j.aiff',
      'k.m4b',
      'l.dsf',
      'm.wv',
      'n.tta',
      'o.mka',
      'P.FLAC',
    ]) {
      expect(track(name).kind, DavKind.audio, reason: name);
    }
    expect(track('movie.mkv').kind, DavKind.video);
    expect(track('notes.txt').kind, DavKind.other);
  });

  test('exotic formats route to MPV on system kernels only', () {
    // iOS automatic/system: AVFoundation covers mp3/flac/m4a,
    // ogg/opus/ape/wma must go to MPV.
    expect(davAudioNeedsMpv('a.mp3', platform: TargetPlatform.iOS), isFalse);
    expect(davAudioNeedsMpv('a.flac', platform: TargetPlatform.iOS), isFalse);
    expect(davAudioNeedsMpv('a.m4a', platform: TargetPlatform.iOS), isFalse);
    expect(davAudioNeedsMpv('a.ogg', platform: TargetPlatform.iOS), isTrue);
    expect(davAudioNeedsMpv('a.opus', platform: TargetPlatform.iOS), isTrue);
    expect(davAudioNeedsMpv('a.ape', platform: TargetPlatform.iOS), isTrue);
    // Android ExoPlayer default: flac/ogg/opus native, ape/wma to MPV.
    expect(
      davAudioNeedsMpv('a.flac', platform: TargetPlatform.android),
      isFalse,
    );
    expect(
      davAudioNeedsMpv('a.opus', platform: TargetPlatform.android),
      isFalse,
    );
    expect(davAudioNeedsMpv('a.ape', platform: TargetPlatform.android), isTrue);
    expect(davAudioNeedsMpv('a.wma', platform: TargetPlatform.android), isTrue);
    // Windows is always MPV already.
    expect(
      davAudioNeedsMpv('a.ape', platform: TargetPlatform.windows),
      isFalse,
    );
  });

  testWidgets('bottom bar shows queue, next, loop toggle and close', (
    tester,
  ) async {
    final controller = DavAudioPlayerController.instance;
    // Resolver fails (no server in tests): queue state and the
    // readable error still drive the bar.
    await controller.playQueue(
      [track('one.mp3'), track('two.flac'), track('three.m4a')],
      0,
      (_) async => throw StateError('offline'),
    );
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: Scaffold(body: DavAudioPlayerBar())),
      ),
    );
    await tester.pump();
    expect(find.textContaining('one.mp3'), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.byTooltip('播放'), findsOneWidget);
    expect(find.byTooltip('上一首'), findsOneWidget);
    expect(find.byTooltip('播放列表'), findsOneWidget);
    expect(find.byTooltip('循环播放（开）'), findsOneWidget);

    await tester.tap(find.byTooltip('下一首'));
    await tester.pumpAndSettle();
    expect(find.textContaining('two.flac'), findsOneWidget);
    expect(find.text('2 / 3'), findsOneWidget);

    await tester.tap(find.byTooltip('循环播放（开）'));
    await tester.pump();
    expect(find.byTooltip('循环播放（关）'), findsOneWidget);
    expect(controller.loop, isFalse);

    await tester.tap(find.byTooltip('播放列表'));
    await tester.pumpAndSettle();
    expect(find.text('播放列表（3 首）'), findsOneWidget);
    expect(find.text('three.m4a'), findsOneWidget);
    await tester.tap(find.text('three.m4a'));
    await tester.pumpAndSettle();
    expect(controller.index, 2);

    await tester.tap(find.byTooltip('关闭播放器'));
    await tester.pumpAndSettle();
    expect(controller.hasQueue, isFalse);
    expect(find.byTooltip('播放'), findsNothing);
  });
}
