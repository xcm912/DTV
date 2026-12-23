import 'package:echotv/services/hls_ad_filter.dart';
import 'package:echotv/services/hls_ad_rules.dart';
import 'package:flutter_test/flutter_test.dart';

const _feifan = '''
#EXTM3U
#EXT-X-MEDIA-SEQUENCE:42
#EXT-X-KEY:METHOD=AES-128,URI="key",IV=0x0000000000000000000000000000002a
#EXTINF:5,
part001.ts
#EXT-X-DISCONTINUITY
#EXTINF:4.866667,
part002.ts
#EXTINF:3.333333,
part003.ts
#EXTINF:5.600000,
part004.ts
#EXTINF:2.866667,
part005.ts
#EXTINF:2.966667,
part006.ts
#EXT-X-DISCONTINUITY
#EXTINF:5,
part007.ts
#EXT-X-DISCONTINUITY
#EXTINF:6.033333,
part008.ts
#EXTINF:3.333333,
part009.ts
#EXTINF:5.766667,
part010.ts
#EXTINF:2.233333,
part011.ts
#EXT-X-DISCONTINUITY
#EXTINF:5,
part012.ts
#EXT-X-ENDLIST
''';

final _feifanUri = Uri.parse('https://vod.ffzy-bofang.com/a/b/index.m3u8');
final _otherUri = Uri.parse('https://example.test/a/b/index.m3u8');

List<String> _segments(String playlist) => playlist
    .split('\n')
    .where((line) => line.isNotEmpty && !line.startsWith('#'))
    .map((line) => Uri.parse(line).pathSegments.last)
    .toList();

String _filter(
  String playlist, {
  Uri? uri,
  Uri? originalUri,
  HlsAdRules rules = const HlsAdRules.empty(),
  List<String> whitelist = const [],
}) => filterHlsAds(
  playlist,
  uri ?? _feifanUri,
  originalUri: originalUri,
  adKeywords: const [],
  whitelist: whitelist,
  sourceRules: rules,
);

void main() {
  test('removes both copies of the identified Shark CDN insertion', () {
    const playlist = '''
#EXTM3U
#EXT-X-KEY:METHOD=NONE
#EXTINF:3,
/20261009/RCP0FQBQ/9622kb/hls/insert.ts
#EXT-X-DISCONTINUITY
#EXT-X-KEY:METHOD=NONE
#EXTINF:3.637,
/movie/2000kb/hls/feature1.ts
#EXT-X-DISCONTINUITY
#EXT-X-KEY:METHOD=NONE
#EXTINF:3,
/20261009/RCP0FQBQ/9622kb/hls/insert.ts
#EXT-X-DISCONTINUITY
#EXT-X-KEY:METHOD=NONE
#EXTINF:3.337,
/movie/9622kb/hls/feature2.ts
#EXT-X-ENDLIST
''';
    final source = Uri.parse('https://v2024.sysybf.com/movie/index.m3u8');
    final filtered = _filter(playlist, uri: source);
    expect(_segments(filtered), ['feature1.ts', 'feature2.ts']);
    expect(filtered, contains('#EXT-X-DISCONTINUITY\n'));
    expect(_segments(_filter(playlist, uri: _otherUri)), [
      'insert.ts',
      'feature1.ts',
      'insert.ts',
      'feature2.ts',
    ]);
  });

  test('removes an SCTE-35 range only at its declared program time', () {
    const playlist = '''
#EXTM3U
#EXT-X-PROGRAM-DATE-TIME:2026-12-05T04:00:00Z
#EXT-X-DATERANGE:ID="ad-1",START-DATE="2026-12-05T04:00:06Z",DURATION=4.0,SCTE35-OUT=0x01
#EXTINF:6.0,
feature1.ts
#EXTINF:4.0,
insertion.ts
#EXTINF:6.0,
feature2.ts
#EXT-X-ENDLIST
''';
    String filter(String input) => filterHlsAds(
      input,
      Uri.parse('https://cdn.test/index.m3u8'),
      adKeywords: const [],
      whitelist: const [],
    );
    final output = filter(playlist);
    expect(output, contains('feature1.ts'));
    expect(output, isNot(contains('insertion.ts')));
    expect(output, contains('feature2.ts'));
    expect(
      filter(playlist.replaceFirst('04:00:06Z', '04:00:08Z')),
      contains('insertion.ts'),
    );
  });

  test(
    'removes a marked preroll on the same CDN and retains the main stream',
    () {
      const manifest = '''
#EXTM3U
#EXT-X-CUE-OUT:10
#EXTINF:5,
item001.ts
#EXT-X-CUE-OUT-CONT:5/10
#EXTINF:5,
item002.ts
#EXT-X-CUE-IN
#EXT-X-DISCONTINUITY
#EXTINF:5,
item003.ts
#EXTINF:5,
item004.ts
#EXT-X-ENDLIST
''';
      final filtered = _filter(manifest, uri: _otherUri);
      expect(_segments(filtered), ['item003.ts', 'item004.ts']);
      expect(filtered, isNot(contains('#EXT-X-CUE')));
      expect(
        _segments(
          _filter(manifest.replaceFirst('#EXT-X-CUE-IN', ''), uri: _otherUri),
        ),
        ['item001.ts', 'item002.ts', 'item003.ts', 'item004.ts'],
      );
    },
  );

  test('removes both Feifan signatures on the same host as the feature', () {
    final playlist = _filter(_feifan);

    expect(_segments(playlist), ['part001.ts', 'part007.ts', 'part012.ts']);
    expect(playlist, contains('#EXT-X-MEDIA-SEQUENCE:42'));
    expect(playlist, contains('URI="https://vod.ffzy-bofang.com/a/b/key"'));
    expect(playlist, contains('https://vod.ffzy-bofang.com/a/b/part007.ts'));
    expect(
      playlist,
      isNot(contains('#EXT-X-DISCONTINUITY\n#EXT-X-DISCONTINUITY')),
    );
    expect(playlist, endsWith('#EXT-X-ENDLIST'));
  });

  test('scopes the Feifan signatures to the observed source domains', () {
    expect(_segments(_filter(_feifan, uri: _otherUri)), hasLength(12));
    expect(
      _segments(_filter(_feifan, uri: _otherUri, originalUri: _feifanUri)),
      hasLength(3),
    );
    expect(
      _segments(
        _filter(_feifan, uri: Uri.parse('https://notffzy-bofang.com/')),
      ),
      hasLength(12),
    );
  });

  test('requires the entire signature, including every segment duration', () {
    final playlist = _filter(_feifan.replaceFirst('4.866667', '4.866666'));

    expect(_segments(playlist), contains('part002.ts'));
    expect(_segments(playlist), isNot(contains('part008.ts')));
  });

  test('deduplicates imported rules and preserves their exclusions', () {
    final rules = HlsAdRules.parse(r'''
    {
      "rules": [
        {"hosts":["EXAMPLE.TEST"], "regex":["(?i)PART00[12]\\.TS$"], "exclude":["part001"]},
        {"hosts":["example.test","example.test"], "regex":["(?i)PART00[12]\\.TS$"], "exclude":["part001"]}
      ],
      "ads":["ads.test","ADS.TEST"]
    }
    ''');

    expect(rules.rules, hasLength(1));
    expect(rules.rules.single.patterns, hasLength(1));
    expect(rules.ads, ['ads.test']);
    expect(
      HlsAdRules.parse(rules.toJsonText()).toJsonText(),
      rules.toJsonText(),
    );
    final playlist = _filter(_feifan, uri: _otherUri, rules: rules);
    expect(_segments(playlist), contains('part001.ts'));
    expect(_segments(playlist), isNot(contains('part002.ts')));
  });

  test('respects the whitelist when a signature matches', () {
    final playlist = _filter(_feifan, whitelist: ['part002.ts']);

    expect(_segments(playlist), contains('part002.ts'));
    expect(_segments(playlist), contains('part001.ts'));
  });

  test('uses duration rules with discontinuity groups', () {
    final rules = HlsAdRules.parse('''
    {
      "rules": [{"hosts":["example"], "regex":["#EXT-X-DISCONTINUITY", "19.633"]}]
    }
    ''');
    final playlist = _filter(_feifan, uri: _otherUri, rules: rules);

    expect(_segments(playlist), isNot(contains('part002.ts')));
    expect(_segments(playlist), contains('part008.ts'));
  });

  test(
    'preserves byte-range playlists and reconstructs sequence-derived AES IVs',
    () {
      final implicitIv = _feifan.replaceFirst(RegExp(r',IV=0x[0-9a-f]+'), '');
      final byteRange = _feifan.replaceFirst(
        'part001.ts',
        '#EXT-X-BYTERANGE:188@0\npart001.ts',
      );

      final encrypted = _filter(implicitIv);
      expect(_segments(encrypted), ['part001.ts', 'part007.ts', 'part012.ts']);
      expect(encrypted, contains('IV=0x0000000000000000000000000000002a'));
      expect(encrypted, contains('IV=0x00000000000000000000000000000030'));
      expect(encrypted, contains('IV=0x00000000000000000000000000000035'));
      expect(_segments(_filter(byteRange)), hasLength(12));
    },
  );

  test('keeps a playable manifest if a rule would remove every segment', () {
    final rules = HlsAdRules.parse(
      r'{"rules":[{"hosts":["*"],"regex":["\\.ts$"]}]}',
    );

    expect(_segments(_filter(_feifan, rules: rules)), hasLength(12));
  });

  // ikun-style collection playlist: preroll + midroll ads under an
  // /ads/ path on the same CDN, feature segments in the title dir.
  String feature(int count, int start) => [
    for (var i = 0; i < count; i++)
      '#EXTINF:6.0,\nhttps://cdn.ikun-example.com/vod/title/${start + i}.ts',
  ].join('\n');
  final ikunPlaylist =
      '''
#EXTM3U
#EXT-X-MEDIA-SEQUENCE:0
#EXTINF:5.0,
https://cdn.ikun-example.com/ads/pre1.ts
#EXTINF:5.0,
https://cdn.ikun-example.com/ads/pre2.ts
#EXT-X-DISCONTINUITY
${feature(30, 1)}
#EXT-X-DISCONTINUITY
#EXTINF:5.0,
https://cdn.ikun-example.com/ads/mid1.ts
#EXTINF:5.0,
https://cdn.ikun-example.com/ads/mid2.ts
#EXT-X-DISCONTINUITY
${feature(30, 31)}
#EXT-X-ENDLIST
''';

  test('removes ikun preroll and midroll ad groups, shifts sequence', () {
    final filtered = _filter(
      ikunPlaylist,
      uri: Uri.parse('https://cdn.ikun-example.com/vod/title/index.m3u8'),
    );
    final segments = _segments(filtered);
    expect(segments, hasLength(60));
    expect(segments.first, '1.ts');
    expect(segments, isNot(contains('pre1.ts')));
    expect(segments, isNot(contains('mid1.ts')));
    // Two preroll segments removed before the first kept segment.
    expect(filtered, contains('#EXT-X-MEDIA-SEQUENCE:2'));
  });

  test('removes a repeated identical ad group at several breaks', () {
    final playlist =
        '''
#EXTM3U
${feature(20, 1)}
#EXT-X-DISCONTINUITY
#EXTINF:4.0,
https://cdn.example.com/promo/spot.ts
#EXT-X-DISCONTINUITY
${feature(20, 21)}
#EXT-X-DISCONTINUITY
#EXTINF:4.0,
https://cdn.example.com/promo/spot.ts
#EXT-X-DISCONTINUITY
${feature(20, 41)}
#EXT-X-ENDLIST
''';
    final filtered = _filter(
      playlist,
      uri: Uri.parse('https://cdn.example.com/vod/title/index.m3u8'),
    );
    expect(_segments(filtered), hasLength(60));
    expect(filtered, isNot(contains('spot.ts')));
  });

  test('does not strip a normal playlist without ad breaks', () {
    final playlist =
        '''
#EXTM3U
#EXT-X-MEDIA-SEQUENCE:0
${feature(40, 1)}
#EXT-X-ENDLIST
''';
    final filtered = _filter(
      playlist,
      uri: Uri.parse('https://cdn.example.com/vod/title/index.m3u8'),
    );
    expect(_segments(filtered), hasLength(40));
    expect(filtered, contains('#EXT-X-MEDIA-SEQUENCE:0'));
  });

  test('live: removes cue-marked ads and shifts the sequence', () {
    const playlist = '''
#EXTM3U
#EXT-X-MEDIA-SEQUENCE:100
#EXTINF:6.0,
live100.ts
#EXT-X-CUE-OUT:10
#EXTINF:5.0,
ad101.ts
#EXTINF:5.0,
ad102.ts
#EXT-X-CUE-IN
#EXTINF:6.0,
live103.ts
''';
    final filtered = filterHlsAds(
      playlist,
      Uri.parse('https://live.example.com/channel/index.m3u8'),
      adKeywords: const [],
      whitelist: const [],
      live: true,
    );
    expect(_segments(filtered), ['live100.ts', 'live103.ts']);
    expect(filtered, contains('#EXT-X-MEDIA-SEQUENCE:100'));
  });

  test('live: heuristics never strip the window head', () {
    // A short foreign first group in a live window is content, not a
    // preroll; only explicit markers may remove live segments.
    final playlist =
        '''
#EXTM3U
#EXT-X-MEDIA-SEQUENCE:200
#EXTINF:4.0,
https://cdn.ikun-example.com/other/head.ts
#EXT-X-DISCONTINUITY
${feature(10, 1)}
''';
    final filtered = filterHlsAds(
      playlist,
      Uri.parse('https://live.example.com/channel/index.m3u8'),
      adKeywords: const [],
      whitelist: const [],
      live: true,
    );
    expect(_segments(filtered), hasLength(11));
    expect(filtered, contains('head.ts'));
  });
}
