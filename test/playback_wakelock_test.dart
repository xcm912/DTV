import 'package:echotv/services/playback_wakelock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<bool> toggles;

  setUp(() {
    PlaybackWakelockLease.resetForTest();
    toggles = [];
    PlaybackWakelockLease.toggleOverride = (enable) async {
      toggles.add(enable);
    };
  });

  tearDown(PlaybackWakelockLease.resetForTest);

  test('playing acquires, pause releases', () {
    final lease = PlaybackWakelockLease();
    lease.setPlaying(true);
    expect(toggles, [true]);
    expect(PlaybackWakelockLease.holderCount, 1);
    lease.setPlaying(false);
    expect(toggles, [true, false]);
    expect(PlaybackWakelockLease.holderCount, 0);
  });

  test('disposing one player never darkens another still playing', () {
    final first = PlaybackWakelockLease()..setPlaying(true);
    final second = PlaybackWakelockLease()..setPlaying(true);
    expect(PlaybackWakelockLease.holderCount, 2);
    // The second acquire re-asserts the global switch.
    expect(toggles, [true, true]);

    first.dispose();
    expect(PlaybackWakelockLease.holderCount, 1);
    expect(toggles, [true, true], reason: 'no disable while one plays');

    second.setPlaying(false);
    expect(toggles, [true, true, false]);
  });

  test('refresh re-asserts after a stray external disable', () {
    final lease = PlaybackWakelockLease()..setPlaying(true);
    toggles.clear();
    lease.refresh();
    expect(toggles, [true]);
  });

  test('repeated playing updates are throttled, release is idempotent', () {
    final lease = PlaybackWakelockLease();
    lease.setPlaying(true);
    lease.setPlaying(true);
    lease.setPlaying(true);
    expect(toggles, [true]);
    lease.release();
    lease.release();
    lease.dispose();
    expect(toggles, [true, false]);
    expect(PlaybackWakelockLease.holderCount, 0);
  });
}
