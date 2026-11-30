// 筛选角色卡明确声明的静态图和字体，并将逻辑名与字节保存到私有侧车。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/core/platform/compatibility/compatibility_assets.dart';
import 'package:nyx/core/platform/compatibility/compatibility_offline_catalog.dart';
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
  final data = root['data'];
  return switch (root['spec']) {
    'chara_card_v2' || 'chara_card_v3' => data is Map<String, dynamic>
        ? data['assets']
        : null,
    _ => root['assets'],
  };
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

bool isCharacterOfflineAssetPath(String path) =>
    path.length + _rendererPrefix.length <= 240 &&
    isCompatibilityAssetPath('$_rendererPrefix$path') &&
    !path.split('/').any((part) => part.endsWith('.')) &&
    _assetExtensions.contains(characterOfflineImageExtension(path));

const _assetExtensions = {
  ...characterOfflineImageExtensions,
  ...characterOfflineFontExtensions,
};

bool isUsableCharacterOfflineAsset(String path, Uint8List bytes) {
  final extension = characterOfflineImageExtension(path);
  return characterOfflineFontExtensions.contains(extension)
      ? isCharacterOfflineFont(extension, bytes)
      : isStaticCharacterOfflineImage(path, bytes);
}

final class CharacterOfflineAssetSelection {
  static const maxEntries = 63; // 兼容渲染器的第 64 项留给应用样式。
  static const maxEntryBytes = compatibilityMaxAssetBytes;
  static final _totalBytes = compatibilityMaxTotalAssetBytes -
      1 -
      compatibilityOfflineTextResources.values.fold<int>(
        0,
        (total, text) => total + utf8.encode(text).length,
      );

  final _files = <String, Uint8List>{};
  final _foldedNames = <String>{};
  var _usedBytes = 0;

  bool get isFull => _files.length >= maxEntries || _usedBytes >= _totalBytes;

  bool canAdd(String path, int length) =>
      !isFull &&
      length > 0 &&
      length <= maxEntryBytes &&
      length <= _totalBytes - _usedBytes &&
      isCharacterOfflineAssetPath(path) &&
      !_foldedNames.contains(path.toLowerCase());

  bool add(String path, Uint8List bytes) {
    if (!canAdd(path, bytes.length)) return false;
    _files[path] = bytes.asUnmodifiableView();
    _foldedNames.add(path.toLowerCase());
    _usedBytes += bytes.length;
    return true;
  }

  Map<String, Uint8List> toMap() => Map.unmodifiable(_files);
}

/// 将逻辑路径保留为纯数据；导入、读出、备份恢复都不拿它们拼接磁盘路径。
abstract final class CharacterOfflineAssetDocument {
  static const fileName = 'offline-assets.json';
  static const maxDocumentBytes = 6 * 1024 * 1024; // 素材经 Base64 编码后仍有界。
  static const _maxBase64Bytes =
      4 * ((CharacterOfflineAssetSelection.maxEntryBytes + 2) ~/ 3);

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
      if (text is! String || text.length > _maxBase64Bytes) _invalid();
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
    if (files.isEmpty || files.length > CharacterOfflineAssetSelection.maxEntries) {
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
