import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'android_video_backend.dart';
import 'ios_video_backend.dart';
import 'windows_video_backend.dart';

class IduanJuDevice {
  static const _channel = MethodChannel('dtv/iduanju_device');

  // video_player 2.10.1 exposes the ID used by its platform implementations.
  static int playerId(VideoPlayerController video) =>
      // ignore: invalid_use_of_visible_for_testing_member
      video.playerId;

  static Player? mediaPlayer(int id) {
    final platform = VideoPlayerPlatform.instance;
    if (platform is WindowsVideoBackend) return mediaKitPlayer(platform, id);
    if (platform is IosVideoBackend) return platform.compatibilityPlayer(id);
    if (platform is AndroidVideoBackend) return platform.mpvPlayer(id);
    return null;
  }

  static bool get supportsPip => Platform.isIOS || Platform.isAndroid;

  static Future<bool> pictureInPicture(int playerId, int width, int height) async =>
      await _channel.invokeMethod<bool>('pictureInPicture', {
        'player': playerId, 'width': width, 'height': height,
      }) ?? false;

  static Future<bool> inPictureInPicture() async =>
      await _channel.invokeMethod<bool>('inPictureInPicture') ?? false;

  static Future<void> stopPictureInPicture() =>
      _channel.invokeMethod<void>('stopPictureInPicture');

  static Future<String> subtitle(int id) async =>
      await _channel.invokeMethod<String>('subtitle', {'player': id}) ?? '';

  static Future<List<Map<String, Object?>>> tracks(int playerId, String kind) async {
    final player = mediaPlayer(playerId);
    if (player != null) {
      final audio = kind == 'audio';
      final selected = audio ? player.state.track.audio.id : player.state.track.subtitle.id;
      final tracks = audio ? player.state.tracks.audio : player.state.tracks.subtitle;
      return [
        for (final track in tracks)
          if (track.id != 'auto' && track.id != 'no')
            {
              'id': track.id,
              'label': track.title ?? track.language ?? track.id,
              'selected': selected == track.id,
            },
      ];
    }
    if (!supportsPip) return [];
    final data = await _channel.invokeListMethod<Object?>('tracks', {'player':playerId,'kind':kind});
    return [
      for (final item in data ?? [])
        if (item is Map) Map<String, Object?>.from(item),
    ];
  }

  static Future<void> selectTrack(int playerId, String kind, String id) async {
    final player = mediaPlayer(playerId);
    if (player != null) {
      if (kind == 'audio') {
        await player.setAudioTrack(player.state.tracks.audio.firstWhere((track) => track.id == id));
      } else {
        await player.setSubtitleTrack(id == 'off' ? SubtitleTrack.no() :
            player.state.tracks.subtitle.firstWhere((track) => track.id == id));
      }
      return;
    }
    await _channel.invokeMethod<void>('selectTrack', {'player':playerId,'kind':kind,'id':id});
  }

  Process? _speech;
  int _speechRequest = 0;

  static bool get supportsSpeech => Platform.isIOS || Platform.isAndroid || Platform.isWindows;

  Future<void> speak(String text) async {
    await stopSpeech();
    final request = _speechRequest;
    if (text.trim().isEmpty) return;
    if (!Platform.isWindows) {
      await _channel.invokeMethod<void>('speak', text);
      return;
    }
    const script = r'''
[Console]::InputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Speech
$speaker = New-Object System.Speech.Synthesis.SpeechSynthesizer
try { $speaker.Speak([Console]::In.ReadToEnd()) } finally { $speaker.Dispose() }
''';
    final command = base64Encode([
      for (final unit in script.codeUnits) ...[unit & 255, unit >> 8],
    ]);
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final process = await Process.start(
      '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
      ['-NoLogo','-NoProfile','-NonInteractive','-WindowStyle','Hidden','-EncodedCommand',command],
    );
    if (request != _speechRequest) {
      process.kill();
      return;
    }
    _speech = process;
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    process.stdin.add(utf8.encode(text));
    await process.stdin.close();
    unawaited(process.exitCode.then((_) {
      if (identical(_speech, process)) _speech = null;
    }));
  }

  Future<void> stopSpeech() async {
    _speechRequest++;
    if (Platform.isWindows) {
      _speech?.kill();
      _speech = null;
    } else if (supportsSpeech) {
      await _channel.invokeMethod<void>('stopSpeech');
    }
  }
}
