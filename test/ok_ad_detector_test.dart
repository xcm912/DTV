import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:echotv/services/hls_ad_filter.dart';
import 'package:echotv/services/hls_ad_rules.dart';
import 'package:echotv/services/ok_ad_detector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';

void main() {
  final reference =
      jsonDecode(File('test/fixtures/ok_ad_reference.json').readAsStringSync())
          as Map;
  for (final sample in reference['cases'] as List) {
    final groups = <List<OkAdSegment>>[];
    var ordinal = 0;
    for (final group in sample['groups'] as List) {
      groups.add([
        for (final s in group as List)
          OkAdSegment(
            ordinal++,
            Uri.parse(s['uri'] as String),
            (s['duration'] as num).toDouble(),
          ),
      ]);
    }
    test('matches archived OK detector: ${sample['name']}', () {
      expect(detectOkHlsAds(groups).toList()..sort(), sample['removed']);
    });
    if ((sample['removed'] as List).isNotEmpty) {
      test('filters archived fixture with source rules: ${sample['name']}', () {
        final input = _playlist(groups);
        final rules = HlsAdRules.parse(
          r'{"rules":[{"hosts":["*"],"regex":["never_matches"]}]}',
        );
        final output = _filter(input, rules: rules);
        final removed = (sample['removed'] as List).toSet();
        expect(_uris(output), [
          for (final s in groups.expand((g) => g))
            if (!removed.contains(s.ordinal)) s.uri.toString(),
        ]);
      });
    }
  }
  test('matches 300 archived bounded URL-distance results', () {
    for (final s in reference['distances'] as List) {
      expect(
        okUrlDistance(s['a'] as String, s['b'] as String, s['cap'] as int),
        s['expected'],
      );
    }
  });
  final groups = <List<OkAdSegment>>[
    [
      for (var i = 0; i < 20; i++)
        OkAdSegment(
          i,
          Uri.parse(
            'https://cdn.example/movie/seg_${i.toString().padLeft(4, '0')}.ts',
          ),
          6,
        ),
    ],
    [
      for (var i = 0; i < 2; i++)
        OkAdSegment(
          i + 20,
          Uri.parse('https://cdn.example/insert/clip_$i.ts'),
          5,
        ),
    ],
    [
      for (var i = 22; i < 42; i++)
        OkAdSegment(
          i,
          Uri.parse(
            'https://cdn.example/movie/seg_${i.toString().padLeft(4, '0')}.ts',
          ),
          6,
        ),
    ],
  ];
  test('white-listed or excluded insertion group stays whole', () {
    final input = _playlist(groups);
    final rules = HlsAdRules.parse(
      r'{"rules":[{"hosts":["*"],"exclude":["clip_0.ts"],"regex":["never_matches"]}]}',
    );
    expect(_uris(_filter(input, whitelist: ['clip_0.ts'])), hasLength(42));
    expect(_uris(_filter(input, rules: rules)), hasLength(42));
  });
  test(
    'live, partial, unsupported encryption and malformed inputs stay intact',
    () {
      final input = _playlist(groups);
      for (final text in [
        input.replaceFirst('#EXT-X-ENDLIST', ''),
        input.replaceFirst(
          '#EXTM3U',
          '#EXTM3U\n#EXT-X-PART:DURATION=1,URI="part.ts"',
        ),
        input.replaceFirst(
          '#EXTM3U',
          '#EXTM3U\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI="key"',
        ),
        input.replaceFirst('#EXTINF:6.0,', '#EXTINF:bad,'),
      ]) {
        expect(_uris(_filter(text)), _uris(text));
      }
    },
  );
  test('implicit AES key rotation preserves original 64-bit ordinals', () {
    const sequence = '18446744073709551500';
    final input = _playlist(groups)
        .replaceFirst(
          '#EXTM3U',
          '#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:$sequence\n#EXT-X-KEY:METHOD=AES-128,URI="first.key?token=keep"',
        )
        .replaceFirst(
          '#EXTINF:5.0,',
          '#EXT-X-KEY:METHOD=AES-128,URI="second.key?token=keep"\n#EXTINF:5.0,',
        );
    final output = _filter(input);
    expect(_uris(output), hasLength(40));
    final iv = (BigInt.parse(sequence) + BigInt.from(22))
        .toRadixString(16)
        .padLeft(32, '0');
    expect(
      output,
      contains(
        'URI="https://cdn.example/movie/second.key?token=keep",IV=0x$iv',
      ),
    );
    expect(output, contains('#EXT-X-MEDIA-SEQUENCE:$sequence'));
  });
  test('encrypted segments still decrypt after removing the leading group', () {
    final reordered = [groups[1], groups[0], groups[2]];
    const sequence = '18446744073709551500';
    final input = _playlist(reordered).replaceFirst(
      '#EXTM3U',
      '#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:$sequence\n#EXT-X-KEY:METHOD=AES-128,URI="key"',
    );
    final output = _filter(input);
    final key = Uint8List.fromList(List.generate(16, (i) => i * 7));
    final payloads = <String, (Uint8List, Uint8List)>{};
    Uint8List iv(BigInt value) => Uint8List.fromList([
      for (var i = 15; i >= 0; i--)
        ((value >> (i * 8)) & BigInt.from(255)).toInt(),
    ]);
    for (final (ordinal, segment) in reordered.expand((g) => g).indexed) {
      final plain = Uint8List.fromList(
        List.generate(32, (i) => (ordinal * 17 + i) % 256),
      );
      final aes = CBCBlockCipher(AESEngine())
        ..init(
          true,
          ParametersWithIV(
            KeyParameter(key),
            iv(BigInt.parse(sequence) + BigInt.from(ordinal)),
          ),
        );
      final encrypted = Uint8List(32);
      for (var offset = 0; offset < 32; offset += 16) {
        aes.processBlock(plain, offset, encrypted, offset);
      }
      payloads[segment.uri.toString()] = (plain, encrypted);
    }
    String? activeIv;
    var decryptedCount = 0;
    for (final line in output.split('\n')) {
      if (line.startsWith('#EXT-X-KEY:')) {
        activeIv = RegExp(r'IV=0x([0-9a-f]+)').firstMatch(line)?.group(1);
      } else if (line.isNotEmpty && !line.startsWith('#')) {
        final (plain, encrypted) = payloads[line]!;
        final aes = CBCBlockCipher(AESEngine())
          ..init(
            false,
            ParametersWithIV(
              KeyParameter(key),
              iv(BigInt.parse(activeIv!, radix: 16)),
            ),
          );
        final decoded = Uint8List(32);
        for (var offset = 0; offset < 32; offset += 16) {
          aes.processBlock(encrypted, offset, decoded, offset);
        }
        expect(decoded, plain);
        decryptedCount++;
      }
    }
    expect(decryptedCount, 40);
  });
  test('explicit IV, init map and signed playback URLs are preserved', () {
    final input = _playlist(groups).replaceFirst(
      '#EXTM3U',
      '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key?auth=keep",IV=0x42\n#EXT-X-MAP:URI="init.mp4?auth=keep"',
    );
    final output = _filter(input);
    expect(_uris(output), hasLength(40));
    expect(output, contains('IV=0x42'));
    expect(output, contains('init.mp4?auth=keep'));
  });
  test('local proxy URL analysis decodes base64 without changing signatures', () {
    final uri = Uri.parse(
      'http://127.0.0.1:8899/proxy/index.m3u8?url=${base64Url.encode(utf8.encode('https://cdn.example/movie/part.ts?auth=keep'))}&signature=keep',
    );
    expect(
      hlsDetectionUri(uri).toString(),
      'https://cdn.example/movie/part.ts?auth=keep',
    );
    expect(
      hlsDetectionUri(
        Uri.parse('https://cdn.example/movie/part.ts?url=invalid'),
      ).host,
      'cdn.example',
    );
  });
}

String _playlist(List<List<OkAdSegment>> groups) => [
  '#EXTM3U',
  for (final (index, group) in groups.indexed) ...[
    if (index > 0) '#EXT-X-DISCONTINUITY',
    for (final s in group) ...['#EXTINF:${s.duration},', s.uri.toString()],
  ],
  '#EXT-X-ENDLIST',
].join('\n');

List<String> _uris(String text) => text
    .split('\n')
    .where((line) => line.isNotEmpty && !line.startsWith('#'))
    .toList();

String _filter(
  String text, {
  HlsAdRules rules = const HlsAdRules.empty(),
  List<String> whitelist = const [],
}) => filterHlsAds(
  text,
  Uri.parse('https://cdn.example/movie/index.m3u8'),
  adKeywords: const [],
  whitelist: whitelist,
  sourceRules: rules,
);
