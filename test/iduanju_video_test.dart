import 'package:echotv/widgets/iduanju_video.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('decodes and orders plugin, player JSON and Bilibili XML comments', () {
    final plugin = parseDanmaku('''
      {"items":[{"time":2.5,"text":"后","color":"#00ff00"},
      {"progress":1250,"text":"先"}, {"time":-1,"text":"无效"}]}
    ''');
    expect(plugin.map((item) => item.time.inMilliseconds), [1250, 2500]);
    expect(plugin.last.color, const Color(0xff00ff00));
    expect(parseDanmaku('{"comments":[{"p":"3,1,255","m":"蓝色"}]}').single.color,
      const Color(0xff0000ff));
    final xml = parseDanmaku('<i><d p="1.8,1,25,16711680">中&amp;文</d></i>').single;
    expect(xml.time, const Duration(milliseconds: 1800));
    expect(xml.text, '中&文');
  });

  test('loads alternate subtitles and keeps playback options across sessions', () async {
    final vtt = parseCaptions('WEBVTT\n\n00:01.000 --> 00:02.000\n示例\n');
    final srt = parseCaptions('1\n00:00:01,000 --> 00:00:02,000\n示例\n');
    expect(vtt.captions.single.text, '示例');
    expect(srt.captions.single.text, '示例');

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = IduanJuVideoSettings(prefs);
    settings.setFill(true);
    settings.setSharpness(2);
    settings.setDanmaku(enabled: false, size: 28, opacity: .6);
    settings.dispose();
    final restored = IduanJuVideoSettings(prefs);
    expect(restored.fill, isTrue);
    expect(restored.sharpness, 2);
    expect(restored.showDanmaku, isFalse);
    expect(restored.danmakuSize, 28);
    expect(restored.danmakuOpacity, .6);
    restored.dispose();
  });
}
