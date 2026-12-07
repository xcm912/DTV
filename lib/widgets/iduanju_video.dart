import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' show NativePlayer;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:xml/xml.dart';

import '../services/iduanju_device.dart';

typedef Danmaku = ({Duration time, String text, Color color});
typedef IduanJuSubtitle = ({String label, Future<ClosedCaptionFile> Function() load});

bool get supportsIduanJuSharpness =>
    Platform.isWindows || ui.ImageFilter.isShaderFilterSupported;

List<Danmaku> parseDanmaku(String data) {
  final rows = <Danmaku>[];
  void add(Object? seconds, Object? text, Object? color) {
    final time = double.tryParse('$seconds');
    if (time == null || !time.isFinite || time < 0 || time > 7 * 86400 ||
        text is! String || text.trim().isEmpty) {
      return;
    }
    final value = int.tryParse('$color') ??
        int.tryParse('$color'.replaceFirst('#', ''), radix: 16) ?? 0xffffff;
    rows.add((time: Duration(milliseconds: (time * 1000).round()),
      text: String.fromCharCodes(text.trim().runes.take(160)),
      color: Color(0xff000000 | (value & 0xffffff))));
  }
  if (data.trimLeft().startsWith('<')) {
    for (final row in XmlDocument.parse(data).findAllElements('d').take(20000)) {
      final fields = (row.getAttribute('p') ?? '').split(',');
      add(fields.first, row.innerText, fields.length > 3 ? fields[3] : null);
    }
  } else {
    final value = jsonDecode(data);
    final comments = value is Map ? value['items'] ?? value['comments'] ?? value['data'] : value;
    if (comments is List) {
      for (final row in comments.take(20000).whereType<Map>()) {
        final fields = (row['p'] is String ? row['p'] as String : '').split(',');
        final progress = double.tryParse('${row['progress']}');
        add(row['time'] ?? (progress == null ? fields.first : progress / 1000), row['text'] ?? row['m'],
            row['color'] ?? (fields.length > 2 ? fields[2] : null));
      }
    }
  }
  return rows..sort((a, b) => a.time.compareTo(b.time));
}

class IduanJuVideoSettings extends ChangeNotifier {
  IduanJuVideoSettings(this._prefs) {
    fill = _prefs.getBool('iduanju_fill') ?? false;
    sharpness = (_prefs.getInt('iduanju_sharpness') ?? 0).clamp(0, 2);
    showDanmaku = _prefs.getBool('iduanju_danmaku') ?? true;
    danmakuSize = (_prefs.getDouble('iduanju_danmaku_size') ?? 22).clamp(14, 34);
    danmakuOpacity = (_prefs.getDouble('iduanju_danmaku_opacity') ?? 0.85).clamp(0.25, 1);
  }

  final SharedPreferences _prefs;
  late bool fill;
  late int sharpness;
  late bool showDanmaku;
  late double danmakuSize;
  late double danmakuOpacity;
  double brightness = 1;
  bool inPictureInPicture = false;

  void setPictureInPicture(bool value) {
    if (inPictureInPicture == value) return;
    inPictureInPicture = value;
    notifyListeners();
  }

  void setFill(bool value) {
    if (fill == value) return;
    fill = value;
    _prefs.setBool('iduanju_fill', value);
    notifyListeners();
  }

  void setSharpness(int value) {
    sharpness = value;
    _prefs.setInt('iduanju_sharpness', value);
    notifyListeners();
  }

  void setDanmaku({bool? enabled, double? size, double? opacity}) {
    showDanmaku = enabled ?? showDanmaku;
    danmakuSize = size ?? danmakuSize;
    danmakuOpacity = opacity ?? danmakuOpacity;
    _prefs.setBool('iduanju_danmaku', showDanmaku);
    _prefs.setDouble('iduanju_danmaku_size', danmakuSize);
    _prefs.setDouble('iduanju_danmaku_opacity', danmakuOpacity);
    notifyListeners();
  }

  void setBrightness(double value) {
    brightness = value.clamp(0.05, 1);
    notifyListeners();
  }
}

class IduanJuVideoSurface extends StatefulWidget {
  const IduanJuVideoSurface({super.key, required this.video, required this.settings,
    required this.danmaku, required this.nativeCaption});

  final VideoPlayerController video;
  final IduanJuVideoSettings settings;
  final ValueListenable<List<Danmaku>> danmaku;
  final ValueListenable<String> nativeCaption;

  @override
  State<IduanJuVideoSurface> createState() => _IduanJuVideoSurfaceState();
}

class _IduanJuVideoSurfaceState extends State<IduanJuVideoSurface> {
  ui.FragmentShader? _shader;
  int _sharpness = -1;
  Future<void> _lastMpvUpdate = Future.value();

  @override
  void initState() {
    super.initState();
    widget.settings.addListener(_sharpen);
    _sharpen();
  }

  Future<void> _sharpen() async {
    final level = widget.settings.sharpness;
    if (level == _sharpness) return;
    _sharpness = level;
    if (Platform.isWindows) {
      _lastMpvUpdate = _lastMpvUpdate.then<void>((_) async {
        if (!mounted || level != _sharpness) return;
        final native = IduanJuDevice.mediaPlayer(IduanJuDevice.playerId(widget.video))?.platform;
        if (native is! NativePlayer) return;
        if (level == 0) {
          await native.setProperty('glsl-shaders', '');
          return;
        }
        final dir = await getTemporaryDirectory();
        final file = File('${dir.path}${Platform.pathSeparator}dtv-sharp-v1-$level.glsl');
        if (!await file.exists()) await file.writeAsString(_mpvShader(level));
        if (mounted) await native.setProperty('glsl-shaders', file.path);
      }).catchError((Object error) => debugPrint('DTV 视频锐化失败：$error'));
    } else if (level != 0 && ui.ImageFilter.isShaderFilterSupported && _shader == null) {
      try {
        final program = await ui.FragmentProgram.fromAsset('shaders/iduanju_sharpness.frag');
        if (mounted && _shader == null) setState(() => _shader = program.fragmentShader());
      } catch (error) {
        debugPrint('DTV 视频锐化失败：$error');
      }
    }
  }

  @override
  void dispose() {
    widget.settings.removeListener(_sharpen);
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = widget.video;
    final size = video.value.size;
    final settings = widget.settings;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        Widget frame = ClipRect(child: SizedBox.expand(child: FittedBox(
          fit: settings.fill ? BoxFit.cover : BoxFit.contain,
          child: SizedBox(width: size.width > 0 ? size.width : 16,
            height: size.height > 0 ? size.height : 9, child: VideoPlayer(video)),
        )));
        if (_shader case final shader? when settings.sharpness != 0) {
          shader.setFloat(2, settings.sharpness == 1 ? 0.35 : 0.8);
          frame = ImageFiltered(imageFilter: ui.ImageFilter.shader(shader), child: frame);
        }
        return Stack(fit: StackFit.expand, children: [
          frame,
          if (settings.brightness < 1)
            ColoredBox(color: Colors.black.withValues(alpha: 1 - settings.brightness)),
          if (settings.showDanmaku)
            IgnorePointer(child: ValueListenableBuilder(valueListenable: widget.danmaku,
              builder: (context, rows, _) => CustomPaint(
                painter: _DanmakuPainter(video, rows, settings.danmakuSize, settings.danmakuOpacity),
              ))),
          IgnorePointer(child: ValueListenableBuilder(valueListenable: widget.nativeCaption,
            builder: (context, subtitle, _) => ValueListenableBuilder(valueListenable: video,
              builder: (context, value, _) {
                final text = value.caption.text.isEmpty ? subtitle : value.caption.text;
                if (text.isEmpty) return const SizedBox.shrink();
                return Align(alignment: const Alignment(0, 0.68), child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  color: Colors.black54,
                  child: Text(text, textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 18)),
                ));
              },
            ),
          )),
        ]);
      },
    );
  }
}

String _mpvShader(int level) => '''
//!HOOK MAIN
//!BIND HOOKED
//!DESC DTV sharpening
vec4 hook() {
    vec2 p = HOOKED_pos;
    vec2 s = HOOKED_pt;
    vec4 c = HOOKED_tex(p);
    vec3 n = HOOKED_tex(p + vec2(s.x, 0.0)).rgb
        + HOOKED_tex(p - vec2(s.x, 0.0)).rgb
        + HOOKED_tex(p + vec2(0.0, s.y)).rgb
        + HOOKED_tex(p - vec2(0.0, s.y)).rgb;
    return vec4(clamp(c.rgb + ${level == 1 ? '0.35' : '0.80'} * (c.rgb - 0.25 * n), 0.0, 1.0), c.a);
}
''';

class _DanmakuPainter extends CustomPainter {
  _DanmakuPainter(this.video, this.rows, this.fontSize, this.opacity) : super(repaint: video);
  final VideoPlayerController video;
  final List<Danmaku> rows;
  final double fontSize, opacity;

  @override
  void paint(Canvas canvas, Size size) {
    final position = video.value.position;
    const lifetime = Duration(seconds: 7);
    final start = position - lifetime;
    var low = 0, high = rows.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (rows[mid].time < start) { low = mid + 1; } else { high = mid; }
    }
    final lanes = (size.height * .38 / (fontSize + 6)).floor().clamp(1, 10);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (var i = low; i < rows.length && i - low < lanes * 3; i++) {
      final row = rows[i];
      if (row.time > position) break;
      final text = TextPainter(text: TextSpan(text: row.text, style: TextStyle(
        color: row.color.withValues(alpha: opacity), fontSize: fontSize,
        shadows: const [Shadow(color: Colors.black, blurRadius: 3)],
      )), textDirection: TextDirection.ltr, maxLines: 1)..layout();
      final progress = (position - row.time).inMilliseconds / lifetime.inMilliseconds;
      text.paint(canvas, Offset(size.width - progress * (size.width + text.width),
        8 + (i % lanes) * (fontSize + 6)));
      text.dispose();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DanmakuPainter old) => rows != old.rows || video != old.video ||
      opacity != old.opacity || fontSize != old.fontSize;
}

Future<List<Danmaku>?> pickDanmaku() async {
  final file = await openFile(acceptedTypeGroups: const [
    XTypeGroup(label: '弹幕', extensions: ['xml', 'json'],
      uniformTypeIdentifiers: ['public.xml', 'public.json'],
      mimeTypes: ['application/xml', 'text/xml', 'application/json']),
  ]);
  if (file == null) return null;
  if (await file.length() > 3 * 1024 * 1024) throw const FormatException('弹幕文件超过 3 MB');
  final rows = parseDanmaku(await file.readAsString());
  if (rows.isEmpty) throw const FormatException('文件中没有可显示的弹幕');
  return rows;
}

Future<ClosedCaptionFile?> pickCaptions() async {
  final file = await openFile(acceptedTypeGroups: const [
    XTypeGroup(label: '字幕', extensions: ['srt', 'vtt'],
      uniformTypeIdentifiers: ['public.text'], mimeTypes: ['text/*', 'application/x-subrip']),
  ]);
  if (file == null) return null;
  if (await file.length() > 2 * 1024 * 1024) throw const FormatException('字幕文件超过 2 MB');
  final text = await file.readAsString();
  return parseCaptions(text);
}

ClosedCaptionFile parseCaptions(String text) {
  final data = text.replaceFirst('\uFEFF', '');
  final captions = data.trimLeft().startsWith('WEBVTT')
      ? WebVTTCaptionFile(data) : SubRipCaptionFile(data);
  if (captions.captions.isEmpty) throw const FormatException('文件中没有可显示的字幕');
  return captions;
}
