import 'dart:math';
import 'dart:typed_data';
import 'package:pointycastle/export.dart';

typedef Mp4Box = ({String type, int start, int size, int header});
typedef _Sample = ({int offset, int size, Uint8List iv, List<(int, int)> spans});

/// Parses ordinary MP4 sample tables and the inline CENC data supplied by a rule.
class HikerCencMp4 {
  HikerCencMp4(Uint8List moov, {this.base = 0}) {
    _parse(moov);
    if (_samples.isEmpty) throw const FormatException('短剧媒体没有可解码的样本表');
  }

  final int base;
  final _samples = <_Sample>[];
  final _patches = <int, String>{};
  int get sampleCount => _samples.length;

  static int u32(Uint8List b, int p) => ByteData.sublistView(b).getUint32(p);
  static int u64(Uint8List b, int p) => ByteData.sublistView(b).getUint64(p);
  static String tag(Uint8List b, int p) => String.fromCharCodes(b.sublist(p, p + 4));

  static Iterable<Mp4Box> boxes(Uint8List b, int start, int end) sync* {
    var p = start;
    while (p + 8 <= end) {
      var size = u32(b, p), header = 8;
      if (size == 1) {
        if (p + 16 > end) throw const FormatException('MP4 长度字段不完整');
        size = u64(b, p + 8); header = 16;
      } else if (size == 0) { size = end - p; }
      if (size < header || p + size > end) throw const FormatException('MP4 结构不完整');
      yield (type: tag(b, p + 4), start: p, size: size, header: header);
      p += size;
    }
  }

  void _parse(Uint8List b) {
    final moov = boxes(b, 0, b.length).firstWhere((box) => box.type == 'moov');
    for (final track in boxes(b, moov.start + moov.header, moov.start + moov.size).where((box) => box.type == 'trak')) {
      Mp4Box? mdia, minf, table;
      mdia = boxes(b, track.start + track.header, track.start + track.size).where((x) => x.type == 'mdia').firstOrNull;
      if (mdia == null) continue;
      final children = boxes(b, mdia.start + mdia.header, mdia.start + mdia.size).toList();
      final handler = children.where((x) => x.type == 'hdlr').firstOrNull;
      if (handler == null) continue;
      final mediaType = tag(b, handler.start + handler.header + 8);
      minf = children.where((x) => x.type == 'minf').firstOrNull;
      if (minf == null) continue;
      table = boxes(b, minf.start + minf.header, minf.start + minf.size).where((x) => x.type == 'stbl').firstOrNull;
      if (table == null) continue;
      final fields = {for (final x in boxes(b, table.start + table.header, table.start + table.size)) x.type: x};
      final senc = fields['senc'], stsd = fields['stsd'], stsz = fields['stsz'], stsc = fields['stsc'];
      final offsets = fields['stco'] ?? fields['co64'];
      if (senc == null || stsd == null || stsz == null || stsc == null || offsets == null) continue;
      final entry = stsd.start + stsd.header + 8;
      final entryType = tag(b, entry + 4);
      var codec = mediaType == 'vide' ? 'avc1' : 'mp4a';
      var ivSize = 8;
      final childStart = entry + 8 + (mediaType == 'vide' ? 78 : 28);
      for (final child in boxes(b, childStart, entry + u32(b, entry))) {
        if (child.type == 'hvcC') codec = 'hvc1';
        if (child.type == 'sinf') {
          _patches[base + child.start + 4] = 'free';
          for (final sinf in boxes(b, child.start + child.header, child.start + child.size)) {
            if (sinf.type == 'frma') codec = tag(b, sinf.start + sinf.header);
            if (sinf.type != 'schi') continue;
            for (final tenc in boxes(b, sinf.start + sinf.header, sinf.start + sinf.size).where((x) => x.type == 'tenc')) {
              ivSize = b[tenc.start + tenc.header + 7];
            }
          }
        }
      }
      if (entryType == 'encv' || entryType == 'enca') _patches[base + entry + 4] = codec;
      if (ivSize != 8 && ivSize != 16) throw const FormatException('不支持此媒体的初始化向量');
      final count = u32(b, stsz.start + stsz.header + 8);
      if (count > 200000) throw const FormatException('媒体样本数过多');
      final defaultSize = u32(b, stsz.start + stsz.header + 4);
      final chunks = u32(b, offsets.start + offsets.header + 4);
      final mappingCount = u32(b, stsc.start + stsc.header + 4);
      if (mappingCount == 0) throw const FormatException('媒体样本映射为空');
      var mapping = 0, sample = 0;
      final flags = u32(b, senc.start + senc.header) & 0xffffff;
      if ((flags & 1) != 0) throw const FormatException('不支持此媒体的样本加密参数');
      final encryptedCount = u32(b, senc.start + senc.header + 4);
      if (encryptedCount != count) throw const FormatException('媒体加密样本数不一致');
      var ivOffset = senc.start + senc.header + 8;
      for (var chunk = 0; chunk < chunks && sample < count; chunk++) {
        while (mapping + 1 < mappingCount && chunk + 1 >= u32(b, stsc.start + stsc.header + 8 + (mapping + 1) * 12)) { mapping++; }
        final perChunk = u32(b, stsc.start + stsc.header + 12 + mapping * 12);
        var offset = offsets.type == 'co64'
            ? u64(b, offsets.start + offsets.header + 8 + chunk * 8)
            : u32(b, offsets.start + offsets.header + 8 + chunk * 4);
        for (var j = 0; j < perChunk && sample < count; j++, sample++) {
          final size = defaultSize != 0 ? defaultSize : u32(b, stsz.start + stsz.header + 12 + sample * 4);
          final iv = Uint8List(16)..setRange(0, ivSize, b.sublist(ivOffset, ivOffset + ivSize));
          ivOffset += ivSize;
          final spans = <(int,int)>[];
          if ((flags & 2) != 0) {
            final n = ByteData.sublistView(b).getUint16(ivOffset); ivOffset += 2;
            for (var k = 0; k < n; k++) {
              spans.add((ByteData.sublistView(b).getUint16(ivOffset), u32(b, ivOffset + 2)));
              ivOffset += 6;
            }
          } else { spans.add((0,size)); }
          if (spans.fold<int>(0,(n,pair)=>n+pair.$1+pair.$2) != size) throw const FormatException('媒体子样本长度不一致');
          _samples.add((offset: offset, size: size, iv: iv, spans: spans));
          offset += size;
        }
      }
      if (sample != count || ivOffset > senc.start + senc.size) throw const FormatException('媒体样本表不完整');
    }
    _samples.sort((a,b)=>a.offset.compareTo(b.offset));
  }

  void decrypt(Uint8List bytes, int offset, Uint8List key) {
    final end = offset + bytes.length;
    final aes = AESEngine()..init(true, KeyParameter(key));
    final mask = Uint8List(16);
    for (final sample in _samples) {
      if (sample.offset >= end) break;
      if (sample.offset + sample.size <= offset) continue;
      var position = sample.offset, encrypted = 0;
      for (final span in sample.spans) {
        position += span.$1;
        final lo = max(position, offset), hi = min(position + span.$2, end);
        for (var p = lo; p < hi;) {
          final streamOffset = encrypted + p - position;
          final block = streamOffset ~/ 16;
          final counter = Uint8List.fromList(sample.iv);
          var carry = block;
          for (var i = 15; i >= 0 && carry > 0; i--) {
            final sum = counter[i] + (carry & 255);
            counter[i] = sum & 255; carry = (carry >> 8) + (sum >> 8);
          }
          aes.processBlock(counter, 0, mask, 0);
          final skip = streamOffset % 16;
          final n = min(16 - skip, hi - p);
          for (var i = 0; i < n; i++) { bytes[p - offset + i] ^= mask[skip + i]; }
          p += n;
        }
        position += span.$2; encrypted += span.$2;
      }
    }
    for (final patch in _patches.entries) {
      for (var i = 0; i < 4; i++) {
        final p = patch.key + i - offset;
        if (p >= 0 && p < bytes.length) bytes[p] = patch.value.codeUnitAt(i);
      }
    }
  }
}
