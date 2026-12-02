enum LivePlaybackHealth { waiting, progressing, stable, stalled }

/// Samples the playback clock every three seconds.
class LiveStallMonitor {
  Duration _position = Duration.zero;
  int _stalled = 0;
  int _advancing = 0;

  void reset(Duration position) {
    _position = position;
    _stalled = 0;
    _advancing = 0;
  }

  LivePlaybackHealth sample(
    Duration position, {
    required bool expectsProgress,
  }) {
    if (position != _position) {
      _position = position;
      _stalled = 0;
      return ++_advancing >= 10
          ? LivePlaybackHealth.stable
          : LivePlaybackHealth.progressing;
    }
    _advancing = 0;
    if (!expectsProgress) {
      _stalled = 0;
    } else if (++_stalled >= 8) {
      return LivePlaybackHealth.stalled;
    }
    return LivePlaybackHealth.waiting;
  }
}
