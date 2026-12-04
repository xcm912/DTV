import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

/// Byte operations used by legacy Hiker rules. The rule receives only bytes.
class HikerCodec {
  static const maxInputBytes = 192 * 1024;
  static const maxRequestKeyChars = maxInputBytes * 4 ~/ 3 + 1024;

  static String run(Map request) {
    try {
      final args = request['args'];
      if (args is! List || args.length < 2) return 'error';
      final data = _bytes(args[1], maxInputBytes);
      final output = switch (args[0]) {
        'md5' => md5.convert(data).bytes,
        'aes' when args.length == 6 => _aes(data, args),
        'inflate' => _inflate(data),
        'gzip' => gzip.encode(data),
        'gunzip' => _inflate(data, compressed: true),
        _ => throw const FormatException('未知数据处理接口'),
      };
      return base64Encode(output);
    } catch (_) {
      return 'error';
    }
  }

  static Uint8List _bytes(Object? value, int limit) {
    if (value is! String || value.length > ((limit + 2) ~/ 3) * 4) {
      throw const FormatException('输入数据过大或格式无效');
    }
    final bytes = base64Decode(value);
    if (bytes.length > limit) throw const FormatException('输入数据过大');
    return bytes;
  }

  static Uint8List _aes(Uint8List data, List args) {
    final key = KeyParameter(_bytes(args[3], 32));
    final encrypt = args[5] == true;
    final mode = args[2];
    final engine = AESEngine();
    if (mode == 'AES/CBC/PKCS5Padding') {
      final iv = _bytes(args[4], 16);
      final cipher = PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(engine))
        ..init(encrypt, PaddedBlockCipherParameters(ParametersWithIV(key, iv), null));
      return cipher.process(data);
    }
    if (mode == 'AES/ECB/PKCS5Padding') {
      final cipher = PaddedBlockCipherImpl(PKCS7Padding(), engine)
        ..init(encrypt, PaddedBlockCipherParameters(key, null));
      return cipher.process(data);
    }
    throw const FormatException('不支持的加密格式');
  }

  static Uint8List _inflate(Uint8List input, {bool compressed = false}) {
    final output = _BoundedBytes();
    final inflater = (compressed ? gzip.decoder : ZLibDecoder()).startChunkedConversion(output);
    inflater.add(input);
    inflater.close();
    return output.bytes.takeBytes();
  }
}

class _BoundedBytes extends ByteConversionSink {
  final bytes = BytesBuilder();

  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > 256 * 1024) {
      throw const FormatException('解压后的数据过大');
    }
    bytes.add(chunk);
  }

  @override
  void close() {}
}
