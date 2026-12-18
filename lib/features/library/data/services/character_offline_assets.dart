// 筛选角色卡明确声明的静态图和字体，并将逻辑名与字节保存到私有侧车。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/core/platform/script_sandbox/sandbox_assets.dart';
import 'package:nyx/core/storage/strict_json.dart';

import 'character_offline_font.dart';
import 'character_offline_image.dart';
import 'nyxcard_document_codec.dart';

const characterEmbeddedAssetPrefixes = ['embeded://', 'embedded://', '__asset:'];
const characterOfflinePortraitName = 'portrait.png';
const _rendererPrefix = 'character/';

String? embeddedCharacterAssetPath(String uri) {
  final lower = uri.toLowerCase();
  for (final prefix in characterEmbeddedAssetPrefixes) {
    if (lower.startsWith(prefix)) return uri.substring(prefix.length);
  }
  return null;
}

Object? characterAssetDeclarations(Map<String, dynamic> root) {
  // 原生信封的附加 spec 字段不改变根层素材声明的位置。
  if (root['format'] == nyxCardDocumentFormat &&
      decodeNyxCardObject(root) is NyxCardDocumentSuccess) {
    return root['assets'];
  }
  if (root['spec'] == 'chara_card_v2' ||
      root['spec'] == 'chara_card_v3') {
    final data = root['data'];
    return data is Map<String, dynamic> ? data['assets'] : null;
  }
  if (root.containsKey('format')) return null;
  return root['assets'];
}

String? characterOfflinePathForReference(String uri) {
  final text = uri.trim();
  final relative = text.startsWith('./')
      ? text.substring(2)
      : text.startsWith('/assets/')
      ? text.substring(1)
      : text;
  final path = embeddedCharacterAssetPath(text) ?? relative;
  return isCharacterOfflineAssetPath(path) ? path : null;
}

/// 只读 assets 中的明确声明，不扫描 HTML、扩展或未声明的 ZIP 条目。
Iterable<String> declaredCharacterOfflinePaths(Object? assets) sync* {
  if (assets is! List) return;
  for (final asset in assets) {
    if (asset is! Map<String, dynamic> || asset['uri'] is! String) continue;
    final path = characterOfflinePathForReference(asset['uri'] as String);
    if (path != null) yield path;
  }
}

const characterOfflineAudioExtensions = {'mp3', 'ogg', 'wav', 'm4a'};
const characterOfflineAudioMimeTypes = {
  'mp3': 'audio/mpeg',
  'ogg': 'audio/ogg',
  'wav': 'audio/wav',
  'm4a': 'audio/mp4',
};

final _offlineAssetPathPattern = RegExp(
  r'^[A-Za-z0-9_-][A-Za-z0-9_.-]*(/[A-Za-z0-9_-][A-Za-z0-9_.-]*)*$',
);

bool isCharacterOfflineAssetPath(String path) {
  if (path.length + _rendererPrefix.length > 240 ||
      !_offlineAssetPathPattern.hasMatch(path) ||
      path.split('/').any((part) => part.endsWith('.'))) {
    return false;
  }
  final ext = characterOfflineImageExtension(path);
  return _assetExtensions.contains(ext) &&
      (characterOfflineAudioExtensions.contains(ext) ||
          isCompatibilityAssetPath('$_rendererPrefix$path'));
}

const _assetExtensions = {
  ...characterOfflineImageExtensions,
  ...characterOfflineFontExtensions,
  ...characterOfflineAudioExtensions,
};

bool isUsableCharacterOfflineAsset(String path, Uint8List bytes) {
  final extension = characterOfflineImageExtension(path);
  if (characterOfflineFontExtensions.contains(extension)) {
    return isCharacterOfflineFont(extension, bytes);
  }
  if (characterOfflineAudioExtensions.contains(extension)) {
    return _isCharacterOfflineAudio(extension, bytes);
  }
  return isStaticCharacterOfflineImage(path, bytes);
}

bool _isCharacterOfflineAudio(String extension, Uint8List bytes) {
  if (bytes.length < 4) return false;
  return switch (extension.toLowerCase()) {
    // MP3: ID3v2 标签或 MPEG 帧同步位（0xFF 0xE0..0xFF）
    'mp3' =>
      (bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33) ||
          (bytes[0] == 0xff && (bytes[1] & 0xe0) == 0xe0),
    // OGG: "OggS"
    'ogg' =>
      bytes[0] == 0x4f &&
          bytes[1] == 0x67 &&
          bytes[2] == 0x67 &&
          bytes[3] == 0x53,
    // WAV: "RIFF"...."WAVE"
    'wav' =>
      bytes.length >= 12 &&
          bytes[0] == 0x52 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x46 &&
          bytes[8] == 0x57 &&
          bytes[9] == 0x41 &&
          bytes[10] == 0x56 &&
          bytes[11] == 0x45,
    // M4A/MP4: ISO BMFF "ftyp" box at offset 4
    'm4a' =>
      bytes.length >= 8 &&
          bytes[4] == 0x66 &&
          bytes[5] == 0x74 &&
          bytes[6] == 0x79 &&
          bytes[7] == 0x70,
    _ => false,
  };
}

final class CharacterOfflineAssetSelection {
  // 供既有会话运行边界引用；素材导入与保存不使用此数量配额。
  static const maxEntries = 63;
  static const int? maxEntryBytes = null;

  final _files = <String, Uint8List>{};
  final _foldedNames = <String>{};
  bool get isFull => false;

  bool canAdd(String path, int length) =>
      !isFull &&
      length > 0 &&
      isCharacterOfflineAssetPath(path) &&
      !_foldedNames.contains(path.toLowerCase());

  bool add(String path, Uint8List bytes) {
    if (!canAdd(path, bytes.length)) return false;
    _files[path] = bytes.asUnmodifiableView();
    _foldedNames.add(path.toLowerCase());
    return true;
  }

  Map<String, Uint8List> toMap() => Map.unmodifiable(_files);
}

/// 将逻辑路径保留为纯数据；导入、读出、备份恢复都不拿它们拼接磁盘路径。
abstract final class CharacterOfflineAssetDocument {
  static const fileName = 'offline-assets.json';
  static const int? maxDocumentBytes = null;

  static Uint8List encode(Map<String, Uint8List> files, Uint8List sourceDocument) {
    _checkEntries(files, sourceDocument);
    final selection = CharacterOfflineAssetSelection();
    final document = <String, String>{};
    for (final entry in files.entries) {
      if (!selection.add(entry.key, entry.value) ||
          !isUsableCharacterOfflineAsset(entry.key, entry.value)) {
        _invalid();
      }
      document[entry.key] = base64Encode(entry.value);
    }
    return Uint8List.fromList(utf8.encode(jsonEncode(document)));
  }

  static Map<String, Uint8List> decode(Uint8List bytes, Uint8List sourceDocument) {
    final raw = decodeStrictJson(bytes, maxBytes: maxDocumentBytes, maxDepth: 1);
    if (raw is! Map<String, dynamic>) _invalid();
    _checkEntries(raw, sourceDocument);
    final selection = CharacterOfflineAssetSelection();
    for (final entry in raw.entries) {
      final text = entry.value;
      if (text is! String) _invalid();
      final asset = base64Decode(text);
      if (!selection.add(entry.key, asset) ||
          !isUsableCharacterOfflineAsset(entry.key, asset)) {
        _invalid();
      }
    }
    return selection.toMap();
  }

  static Iterable<String> declaredPaths(Uint8List sourceDocument) {
    final root = jsonDecode(utf8.decode(sourceDocument));
    if (root is! Map<String, dynamic>) _invalid();
    return declaredCharacterOfflinePaths(characterAssetDeclarations(root));
  }

  static void _checkEntries(Map<String, Object?> files, Uint8List sourceDocument) {
    if (files.isEmpty) {
      _invalid();
    }
    final unverified = files.keys.toSet();
    for (final path in declaredPaths(sourceDocument)) {
      unverified.remove(path);
      if (unverified.isEmpty) return;
    }
    _invalid();
  }

  static Never _invalid() =>
      throw const FormatException('Invalid character offline asset bundle');
}
