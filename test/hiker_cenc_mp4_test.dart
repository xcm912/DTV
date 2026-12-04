import 'dart:convert';
import 'dart:typed_data';
import 'package:echotv/services/hiker_cenc_mp4.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';

List<int> u32(int value) => (ByteData(4)..setUint32(0,value)).buffer.asUint8List();
List<int> box(String type,List<int> data) => [...u32(data.length+8),...ascii.encode(type),...data];

Uint8List moov(int offset) {
  final entry=box('encv',[...List.filled(78,0),...box('avcC',[]),
    ...box('sinf',[...box('frma',ascii.encode('avc1')),
      ...box('schi',box('tenc',[...u32(0),0,0,1,8,...List.filled(16,0)]))])]);
  final table=box('stbl',[
    ...box('stsd',[...u32(0),...u32(1),...entry]),
    ...box('stsz',[...u32(0),...u32(0),...u32(2),...u32(37),...u32(29)]),
    ...box('stco',[...u32(0),...u32(1),...u32(offset)]),
    ...box('stsc',[...u32(0),...u32(1),...u32(1),...u32(2),...u32(1)]),
    ...box('senc',[...u32(0),...u32(2),...List.generate(8,(i)=>i+1),...List.generate(8,(i)=>i+9)]),
  ]);
  return Uint8List.fromList(box('moov',box('trak',box('mdia',[
    ...box('hdlr',[...u32(0),...u32(0),...ascii.encode('vide')]),...box('minf',table)]))));
}

void main() {
  test('MP4 decryption patches codecs and supports unaligned seek ranges', () {
    final key=Uint8List.fromList(List.generate(16,(i)=>i));
    final plain=Uint8List.fromList(List.generate(66,(i)=>(i*31+7)&255));
    final index=moov(moov(0).length+8);
    final encrypted=<int>[];
    for (var i=0;i<2;i++) {
      final iv=Uint8List(16)..setRange(0,8,List.generate(8,(j)=>j+i*8+1));
      final cipher=SICStreamCipher(AESEngine())..init(true,ParametersWithIV(KeyParameter(key),iv));
      encrypted.addAll(cipher.process(i==0?plain.sublist(0,37):plain.sublist(37)));
    }
    final file=Uint8List.fromList([...index,...box('mdat',encrypted)]);
    final data=HikerCencMp4(index);
    expect(data.sampleCount,2);
    final decoded=Uint8List.fromList(file);
    data.decrypt(decoded,0,key);
    expect(decoded.sublist(index.length+8),plain);
    expect(ascii.decode(decoded,allowInvalid:true),contains('avc1'));
    expect(ascii.decode(decoded,allowInvalid:true),isNot(contains('encv')));
    for (final start in [0,index.length+11,index.length+39,index.length+51]) {
      final end=(start+21).clamp(0,file.length);
      final partial=Uint8List.fromList(file.sublist(start,end));
      data.decrypt(partial,start,key);
      expect(partial,decoded.sublist(start,end));
    }
  });
}
