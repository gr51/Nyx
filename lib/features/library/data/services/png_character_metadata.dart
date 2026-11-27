// 校验 PNG 容器和资源限制，读写角色卡文本并剥离导出头像的原有元数据。
import 'dart:convert' show base64Encode;
import 'dart:io' show ZLibDecoder;
import 'dart:typed_data';

import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';

const _signature = [137, 80, 78, 71, 13, 10, 26, 10];
const _header = 0x49484452; // IHDR
const _end = 0x49454e44; // IEND
const _imageData = 0x49444154; // IDAT
const _text = 0x74455874; // tEXt
const _internationalText = 0x69545874; // iTXt

bool isPng(List<int> bytes) {
  if (bytes.length < _signature.length) return false;
  for (var i = 0; i < _signature.length; i++) {
    if (bytes[i] != _signature[i]) return false;
  }
  return true;
}

/// Validates the container and reads the preferred card chunk, if present.
Uint8List? inspectCharacterPng(Uint8List bytes, {bool readMetadata = true}) {
  if (bytes.length > maxCardFileBytes) _tooLarge();
  if (!isPng(bytes)) _invalidPng();
  final data = ByteData.sublistView(bytes);
  var offset = _signature.length;
  var hasImageData = false;
  (int, int, int)? v3;
  (int, int, int)? legacy;

  while (bytes.length - offset >= 12) {
    final size = data.getUint32(offset);
    final type = data.getUint32(offset + 4);
    final start = offset + 8;
    final end = start + size;
    if (end > bytes.length - 4 ||
        _crc32(bytes, offset + 4, end) != data.getUint32(end)) {
      _invalidPng();
    }
    if (offset == _signature.length) {
      if (type != _header || size != 13) _invalidPng();
      final width = data.getUint32(start);
      final height = data.getUint32(start + 4);
      if (width == 0 || height == 0) _invalidPng();
      if (width > maxPortraitDimension ||
          height > maxPortraitDimension ||
          width * height > maxPortraitPixels) {
        _tooLarge();
      }
    } else if (type == _header) {
      _invalidPng();
    }
    offset = end + 4;

    if (type == _imageData && size > 0) hasImageData = true;
    if (type == _end) {
      if (size != 0 || !hasImageData || offset != bytes.length) _invalidPng();
      final chosen = v3 ?? legacy;
      return chosen == null
          ? null
          : _readText(bytes, chosen.$1, chosen.$2, chosen.$3);
    }
    if (!readMetadata || (type != _text && type != _internationalText)) {
      continue;
    }
    final separator = _separator(bytes, start, end, maxLength: 80);
    if (separator == -1) continue;
    // Writers disagree on keyword casing; match the way SillyTavern reads it.
    final key = String.fromCharCodes(bytes, start, separator).toLowerCase();
    if (key == 'ccv3') v3 ??= (type, separator + 1, end);
    if (key == 'chara') legacy ??= (type, separator + 1, end);
  }
  _invalidPng();
}

/// Retains the default image and basic rendering chunks, not old card text
/// or opaque metadata. A standalone PNG gets one freshly written
/// base64 tEXt chunk in the format understood by the card importer.
Uint8List rewriteCharacterPngForExport(
  Uint8List portrait, {
  required int maxBytes,
  Uint8List? document,
  bool useV3Keyword = false,
}) {
  inspectCharacterPng(portrait, readMetadata: false);
  final output = BytesBuilder();
  void add(List<int> bytes) {
    if (bytes.length > maxBytes - output.length) _tooLarge();
    output.add(bytes);
  }

  add(_signature);
  final data = ByteData.sublistView(portrait);
  for (var offset = _signature.length; offset < portrait.length;) {
    final size = data.getUint32(offset);
    final type = data.getUint32(offset + 4);
    final next = offset + 12 + size;
    if (type == _end && document != null) {
      add(
        _cardTextChunk(
          document,
          useV3Keyword ? 'ccv3' : 'chara',
          maxBytes - output.length - (next - offset),
        ),
      );
    }
    if (_keepImageChunk(type, size)) {
      add(Uint8List.sublistView(portrait, offset, next));
    } else if ((type & 0x20000000) == 0) {
      // An unknown or invalid critical chunk cannot be dropped safely.
      _invalidPng();
    }
    offset = next;
  }
  return output.takeBytes();
}

bool _keepImageChunk(int type, int size) => switch (type) {
  _header || _imageData || _end => true,
  0x504c5445 => size > 0 && size <= 768 && size % 3 == 0, // PLTE
  0x74524e53 => size > 0 && size <= 256, // tRNS
  0x67414d41 => size == 4, // gAMA
  0x6348524d => size == 32, // cHRM
  0x73524742 => size == 1, // sRGB
  0x73424954 => size > 0 && size <= 4, // sBIT
  _ => false,
};

Uint8List _cardTextChunk(Uint8List document, String key, int maxBytes) {
  final encodedLength = 4 * ((document.length + 2) ~/ 3);
  final size = key.length + 1 + encodedLength;
  if (encodedLength > maxCardMetadataBytes || size + 12 > maxBytes) _tooLarge();
  final chunk = Uint8List(size + 12);
  final data = ByteData.sublistView(chunk);
  data.setUint32(0, size);
  data.setUint32(4, _text);
  chunk.setRange(8, 8 + key.length, key.codeUnits);
  chunk.setRange(9 + key.length, 8 + size, base64Encode(document).codeUnits);
  data.setUint32(8 + size, _crc32(chunk, 4, 8 + size));
  return chunk;
}

Uint8List _readText(Uint8List bytes, int type, int start, int end) {
  var compressed = false;
  if (type == _internationalText) {
    if (end - start < 4 || bytes[start] > 1 || bytes[start + 1] != 0) {
      _invalidMetadata();
    }
    compressed = bytes[start] == 1;
    final languageEnd = _separator(bytes, start + 2, end);
    if (languageEnd == -1) _invalidMetadata();
    final keywordEnd = _separator(bytes, languageEnd + 1, end);
    if (keywordEnd == -1) _invalidMetadata();
    start = keywordEnd + 1;
  }
  if (end - start > maxCardMetadataBytes) _tooLarge();
  final text = Uint8List.sublistView(bytes, start, end);
  if (!compressed) return text;

  final output = _BoundedMetadata();
  try {
    final decoder = ZLibDecoder().startChunkedConversion(output);
    decoder.add(text);
    decoder.close();
  } on FormatException {
    _invalidMetadata();
  }
  return output.bytes.takeBytes();
}

int _separator(Uint8List bytes, int start, int end, {int? maxLength}) {
  for (var i = start; i < end; i++) {
    if (maxLength != null && i - start >= maxLength) break;
    if (bytes[i] == 0) return i;
  }
  return -1;
}

Never _invalidPng() =>
    throw const CharacterImportException(CharacterImportIssue.invalidPortrait);

Never _invalidMetadata() =>
    throw const CharacterImportException(CharacterImportIssue.invalidCard);

Never _tooLarge() =>
    throw const CharacterImportException(CharacterImportIssue.fileTooLarge);

final class _BoundedMetadata implements Sink<List<int>> {
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (chunk.length > maxCardMetadataBytes - bytes.length) _tooLarge();
    bytes.add(chunk);
  }

  @override
  void close() {}
}

final _crcTable = Uint32List.fromList([
  for (var i = 0; i < 256; i++) _crcEntry(i),
]);

int _crcEntry(int value) {
  for (var bit = 0; bit < 8; bit++) {
    value = (value >>> 1) ^ (value.isOdd ? 0xedb88320 : 0);
  }
  return value;
}

int _crc32(Uint8List bytes, int start, int end) {
  var crc = 0xffffffff;
  for (var i = start; i < end; i++) {
    crc = _crcTable[(crc ^ bytes[i]) & 0xff] ^ (crc >>> 8);
  }
  return crc ^ 0xffffffff;
}
