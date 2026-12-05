// 将原生执行域文件作为独立有界侧车保存，校验声明全集并返回不可变字节副本。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/core/storage/strict_json.dart';

import '../../domain/models/character_import_limits.dart';
import '../../domain/models/nyx_card_script_blueprint.dart';
import 'character_offline_assets.dart';
import 'character_offline_font.dart';
import 'character_offline_image.dart';
import 'nyx_card_script_codec.dart';
import 'nyxcard_document_codec.dart';

final class NyxCardScriptLimitException extends FormatException {
  const NyxCardScriptLimitException() : super('原生卡脚本文件超出插件资源预算');
}

abstract final class CharacterNativeScriptDocument {
  static const fileName = 'native-script-files.json';
  // 16 MiB 字节经 Base64 编码，另留声明路径及 JSON 信封空间。
  static const maxDocumentBytes = 23 * 1024 * 1024;

  static NyxCardScriptBlueprint? blueprintOf(Uint8List sourceDocument) {
    if (sourceDocument.length > maxCardDocumentBytes) _invalid();
    final root = jsonDecode(utf8.decode(sourceDocument));
    if (root is! Map<String, Object?>) _invalid();
    if (root['format'] != nyxCardDocumentFormat) return null;
    final envelope = decodeNyxCardDocument(sourceDocument);
    if (envelope is! NyxCardDocumentSuccess) {
      throw const FormatException('原生脚本缺少有效 NyxCard 信封');
    }
    final card = envelope.document['card'] as Map<String, Object?>;
    final native = card['native'];
    return native is Map<String, Object?> && native.containsKey('script')
        ? NyxCardScriptCodec.decode(native['script'])
        : null;
  }

  static Uint8List encode(
    Map<String, List<int>> files,
    Uint8List sourceDocument,
  ) {
    final checked = validateFiles(blueprintOf(sourceDocument), files);
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'version': 1,
      'files': {
        for (final entry in checked.entries)
          entry.key: base64Encode(entry.value),
      },
    })));
    if (bytes.length > maxDocumentBytes) {
      throw const NyxCardScriptLimitException();
    }
    return bytes;
  }

  static Map<String, Uint8List> decode(
    Uint8List bytes,
    Uint8List sourceDocument,
  ) {
    final raw = decodeStrictJson(bytes, maxBytes: maxDocumentBytes, maxDepth: 2);
    if (raw is! Map<String, Object?> ||
        raw.length != 2 || raw['version'] is! int || raw['version'] != 1 ||
        raw['files'] is! Map<String, Object?>) {
      _invalid();
    }
    return decodeFiles(raw['files'], sourceDocument);
  }

  /// 与侧车相同的规范 Base64 文件表，供回收站 JSON 快照复用有界解码。
  static Map<String, Uint8List> decodeFiles(
    Object? raw,
    Uint8List sourceDocument,
  ) {
    if (raw is! Map<String, Object?>) _invalid();
    final encoded = raw;
    final script = blueprintOf(sourceDocument);
    _checkKeys(script, encoded);
    final sizes = <String, int>{};
    for (final entry in encoded.entries) {
      final text = entry.value;
      if (text is! String || text.length % 4 != 0) _invalid();
      // 写入契约使用规范 Base64；先算长度再分配解码缓冲区。
      final padding = text.endsWith('==') ? 2 : text.endsWith('=') ? 1 : 0;
      sizes[entry.key] = text.length ~/ 4 * 3 - padding;
    }
    checkFileSizes(script, sizes);
    final files = <String, Uint8List>{};
    for (final entry in encoded.entries) {
      final text = entry.value as String;
      final file = base64Decode(text);
      if (base64Encode(file) != text || file.length != sizes[entry.key]) {
        _invalid();
      }
      files[entry.key] = file;
    }
    return validateFiles(script, files);
  }

  static void checkFileSizes(
    NyxCardScriptBlueprint? script,
    Map<String, int> sizes,
  ) {
    _checkKeys(script, sizes);
    const limits = NyxCardScriptCodec.limits;
    var total = 0;
    var js = 0;
    var css = 0;
    for (final entry in sizes.entries) {
      final size = entry.value;
      if (size < 0) _invalid();
      total += size;
      switch (characterOfflineImageExtension(entry.key)) {
        case 'js' || 'mjs':
          js += size;
        case 'css':
          css += size;
      }
      if (size > limits.fileBytes || total > limits.totalBytes ||
          js > limits.jsBytes || css > limits.cssBytes) {
        throw const NyxCardScriptLimitException();
      }
    }
  }

  static Map<String, Uint8List> validateFiles(
    NyxCardScriptBlueprint? script,
    Map<String, List<int>> files,
  ) {
    checkFileSizes(script, {
      for (final entry in files.entries) entry.key: entry.value.length,
    });
    final result = <String, Uint8List>{};
    for (final path in script?.files ?? const <String>[]) {
      final input = files[path]!;
      if (input.any((byte) => byte < 0 || byte > 255)) _invalid();
      final bytes = Uint8List.fromList(input);
      final extension = characterOfflineImageExtension(path);
      if (const {'js', 'mjs', 'css'}.contains(extension)) {
        utf8.decode(bytes);
      } else if ((characterOfflineImageExtensions.contains(extension) ||
              characterOfflineFontExtensions.contains(extension)) &&
          !isUsableCharacterOfflineAsset(path, bytes)) {
        _invalid();
      }
      result[path] = bytes.asUnmodifiableView();
    }
    return Map.unmodifiable(result);
  }

  static void _checkKeys(NyxCardScriptBlueprint? script, Map<String, Object?> files) {
    if (script == null) {
      if (files.isNotEmpty) _invalid();
      return;
    }
    final checked = NyxCardScriptCodec.decode(script.toJson());
    if (files.length != checked.files.length ||
        !checked.files.every(files.containsKey)) {
      _invalid();
    }
  }

  static Never _invalid() =>
      throw const FormatException('原生卡脚本侧车与文件声明不一致');
}
