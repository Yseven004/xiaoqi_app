import 'dart:convert';
import 'dart:io' show ZLibDecoder;
import 'dart:typed_data';

import 'package:characters/characters.dart';
import 'package:image/image.dart' as image;

const accountProfileRequestByteLimit = 700 * 1024;
const _avatarByteLimit = 512 * 1024;
const _avatarSideLimit = 256;
const _invalidAvatar = FormatException('头像必须是有效的方形 PNG 图片，边长不能超过 256 像素');
final _nicknameControls = RegExp(r'[\p{Cc}\p{Zl}\p{Zp}]', unicode: true);

({Map<String, dynamic> value, int revision}) parseAccountProfile(
  Map<String, dynamic> body,
) {
  final rawNickname = body['nickname'];
  final revision = body['revision'];
  if (rawNickname is! String ||
      rawNickname.length > 256 ||
      _nicknameControls.hasMatch(rawNickname)) {
    throw const FormatException('昵称格式无效');
  }
  final nickname = rawNickname.trim();
  if (nickname.characters.length > 24) {
    throw const FormatException('昵称不能超过 24 个字符');
  }
  if (revision is! int || revision < 0 || revision >= 0x7fffffffffffffff) {
    throw const FormatException('个人资料版本无效');
  }
  if (!body.containsKey('avatar_base64')) {
    throw const FormatException('缺少头像信息');
  }
  return (
    value: {
      'nickname': nickname,
      'avatar_base64': _normalizeAvatar(body['avatar_base64']),
    },
    revision: revision,
  );
}

String? _normalizeAvatar(Object? raw) {
  if (raw == null) return null;
  if (raw is! String) throw _invalidAvatar;
  if (raw.length > (_avatarByteLimit + 2) ~/ 3 * 4) {
    throw const FormatException('头像不能超过 512 KB');
  }

  late final Uint8List bytes;
  try {
    bytes = base64Decode(raw);
  } on FormatException {
    throw _invalidAvatar;
  }
  if (bytes.length > _avatarByteLimit) {
    throw const FormatException('头像不能超过 512 KB');
  }
  try {
    final decoded = image.decodePng(_validatePng(bytes), frame: 0);
    if (decoded == null) throw _invalidAvatar;
    // Copy just the pixels so source metadata never becomes account data.
    final pixels = decoded.getBytes(order: image.ChannelOrder.rgba);
    final sanitized = image.Image.fromBytes(
      width: decoded.width,
      height: decoded.height,
      bytes: pixels.buffer,
      bytesOffset: pixels.offsetInBytes,
      numChannels: 4,
    );
    return base64Encode(image.encodePng(sanitized));
  } on FormatException {
    throw _invalidAvatar;
  } on image.ImageException {
    throw _invalidAvatar;
  } on RangeError {
    throw _invalidAvatar;
  }
}

Uint8List _validatePng(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  if (bytes.length < 33 ||
      data.getUint32(0) != 0x89504e47 ||
      data.getUint32(4) != 0x0d0a1a0a ||
      data.getUint32(8) != 13 ||
      data.getUint32(12) != 0x49484452) {
    throw _invalidAvatar;
  }
  final side = data.getUint32(16);
  final color = data.getUint8(25);
  if (side == 0 ||
      side > _avatarSideLimit ||
      data.getUint32(20) != side ||
      data.getUint8(24) != 8 ||
      (color != 2 && color != 6) ||
      data.getUint8(26) != 0 ||
      data.getUint8(27) != 0 ||
      data.getUint8(28) != 0) {
    throw _invalidAvatar;
  }

  // Flutter sends static true-color PNGs. Pass only their required image
  // chunks to the decoder and bound inflation independently of their header.
  final clean = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(bytes, 0, 33));
  final compressed = BytesBuilder(copy: false);
  for (var offset = 33; offset + 12 <= bytes.length;) {
    final size = data.getUint32(offset);
    final end = offset + 12 + size;
    if (end > bytes.length) break;
    final kind = data.getUint32(offset + 4);
    if (kind == 0x49444154) {
      compressed.add(Uint8List.sublistView(bytes, offset + 8, end - 4));
      clean.add(Uint8List.sublistView(bytes, offset, end));
    } else if (kind == 0x49454e44) {
      if (end != bytes.length ||
          size != 0 ||
          data.getUint32(end - 4) != 0xae426082 ||
          compressed.isEmpty) {
        break;
      }
      final rowSize = 1 + side * (color == 6 ? 4 : 3);
      final zlib = compressed.takeBytes();
      ZLibDecoder()
          .startChunkedConversion(_PngRowLimit(rowSize, side * rowSize))
          .addSlice(zlib, 0, zlib.length, true);
      clean.add(Uint8List.sublistView(bytes, offset, end));
      return clean.takeBytes();
    } else if ((data.getUint8(offset + 4) & 0x20) == 0 ||
        kind == 0x6163544c || // acTL: animated PNG control
        kind == 0x6663544c || // fcTL: animated frame control
        kind == 0x66644154 || // fdAT: animated frame data
        kind == 0x74524e53) {
      // tRNS: transparency must use an alpha channel
      break;
    }
    offset = end;
  }
  throw _invalidAvatar;
}

class _PngRowLimit implements Sink<List<int>> {
  _PngRowLimit(this.rowSize, this.expectedBytes);

  final int rowSize;
  final int expectedBytes;
  int count = 0;
  int nextFilter = 0;

  @override
  void add(List<int> data) {
    final end = count + data.length;
    if (end > expectedBytes) throw _invalidAvatar;
    for (; nextFilter < end; nextFilter += rowSize) {
      if (data[nextFilter - count] > 4) throw _invalidAvatar;
    }
    count = end;
  }

  @override
  void close() {
    if (count != expectedBytes) throw _invalidAvatar;
  }
}
