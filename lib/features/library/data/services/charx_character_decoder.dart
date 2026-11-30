// 读取 CHARX 根卡片、静态封面和明确声明的离线素材，不安装或执行包内内容。
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:nyx/core/platform/bounded_raster_image.dart';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import 'character_archive_reader.dart';
import 'character_card_decoder.dart';
import 'character_offline_assets.dart';
import 'character_offline_image.dart';
import 'nyxcard_package_codec.dart';

export 'character_offline_assets.dart' show characterEmbeddedAssetPrefixes;

bool isCharacterArchive(Uint8List bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x50 &&
    bytes[1] == 0x4b &&
    bytes[2] == 3 &&
    bytes[3] == 4;

CharacterImportDraft decodeCharacterArchive(Uint8List bytes) {
  try {
    if (bytes.length > maxCardFileBytes) {
      throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
    }
    if (!isCharacterArchive(bytes)) throw const FormatException();
    final archive = CharacterArchiveReader(bytes);
    final document = archive.readFile('card.json');
    if (document == null) throw const FormatException();
    final card = decodeCharacterDocument(
      document,
      id: 'import-${sha256.convert(bytes)}',
    );
    // 只按已校验的 v1 信封区分原生 ZIP 与 CHARX，不依赖文件名或 MIME。
    if (card.format == CharacterCardFormat.nyxCard) {
      return decodeNyxCardPackage(
        archive: archive,
        sourceDocument: document,
        card: card,
      );
    }
    final root = jsonDecode(utf8.decode(document)) as Map<String, dynamic>;
    final declarations = characterAssetDeclarations(root);
    final portrait = _portrait(declarations, archive);
    return CharacterImportDraft(
      card: card,
      sourceDocument: document,
      portraitBytes: portrait?.bytes,
      portraitError: portrait?.error,
      portraitNeedsNormalization:
          portrait != null && portrait.bytes != null && portrait.format != 'png',
      portraitIsOptional: portrait != null,
      offlineAssets: _readOfflineAssets(declarations, archive, portrait),
    );
  } on CharacterImportException {
    rethrow;
  } catch (_) {
    throw const CharacterImportException(CharacterImportIssue.invalidCard);
  }
}

/// 从已声明的静态图标中优先选择 main，否则用第一张。
({int index, String path, String format})? findEmbeddedCharacterImageIcon(
  Object? assets, {
  Set<String> formats = const {'png', 'jpg', 'jpeg', 'webp'},
}) {
  if (assets is! List) return null;
  ({int index, String path, String format})? first;
  for (var index = 0; index < assets.length; index++) {
    final asset = assets[index];
    if (asset is! Map<String, Object?>) continue;
    final type = asset['type'];
    final uri = asset['uri'];
    if (type is! String || type.toLowerCase() != 'icon' || uri is! String) {
      continue;
    }
    final path = embeddedCharacterAssetPath(uri.trim());
    if (path == null) continue;
    final format = characterOfflineImageExtension(path).toLowerCase();
    if (!formats.contains(format)) continue;
    try {
      checkCharacterArchivePath(path);
    } on CharacterImportException {
      continue;
    }
    final ext = asset['ext'];
    if (ext != null) {
      if (ext is! String) continue;
      final declared = ext.trim().replaceFirst(RegExp(r'^\.'), '').toLowerCase();
      if (declared.isNotEmpty && _imageFormat(declared) != _imageFormat(format)) {
        continue;
      }
    }
    final icon = (index: index, path: path, format: format);
    if (asset['name'] case final String name when name.toLowerCase() == 'main') {
      return icon;
    }
    first ??= icon;
  }
  return first;
}

String _imageFormat(String extension) => extension == 'jpeg' ? 'jpg' : extension;

({int index, String path})? findEmbeddedCharacterPngIcon(Object? assets) {
  final icon = findEmbeddedCharacterImageIcon(assets, formats: const {'png'});
  return icon == null ? null : (index: icon.index, path: icon.path);
}

typedef _ArchivePortrait = ({
  String path,
  String format,
  Uint8List? bytes,
  CharacterImportIssue? error,
});

_ArchivePortrait? _portrait(Object? assets, CharacterArchiveReader archive) {
  final icon = findEmbeddedCharacterImageIcon(assets);
  if (icon == null) return null;
  final path = icon.path;
  final format = icon.format;
  final size = archive.fileSize(path);
  if (size == null) return null;
  try {
    if (size > BoundedRasterImage.maxBytes) {
      throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
    }
    final bytes = archive.readFile(path);
    if (bytes == null || !isStaticCharacterOfflineImage(path, bytes)) {
      throw const CharacterImportException(CharacterImportIssue.invalidPortrait);
    }
    return (path: path, format: format, bytes: bytes, error: null);
  } on CharacterImportException catch (error) {
    // ZIP 与根卡已通过预检，单一可选封面读取失败不影响卡片。
    return (path: path, format: format, bytes: null, error: error.issue);
  }
}

Map<String, Uint8List> _readOfflineAssets(
  Object? declarations,
  CharacterArchiveReader archive,
  _ArchivePortrait? portrait,
) {
  final selection = CharacterOfflineAssetSelection();
  final seen = <String>{};
  final sourceBytes = portrait?.bytes;
  // 优先保留要转码的源图；PNG 按声明顺序，不挤掉重导时已有的素材。
  if (portrait != null && portrait.format != 'png') {
    seen.add(portrait.path);
    if (sourceBytes != null) selection.add(portrait.path, sourceBytes);
  }
  for (final path in declaredCharacterOfflinePaths(declarations)) {
    if (selection.isFull) break;
    final size = archive.fileSize(path);
    if (size == null || !selection.canAdd(path, size) || !seen.add(path)) {
      continue;
    }
    if (path == portrait?.path) {
      if (sourceBytes != null) selection.add(path, sourceBytes);
      continue;
    }
    try {
      final bytes = archive.readFile(path);
      if (bytes != null && isUsableCharacterOfflineAsset(path, bytes)) {
        selection.add(path, bytes);
      }
    } on CharacterImportException {
      // 跳过读取失败的可选条目；原始声明仍随 card.json 保存。
    }
  }
  return selection.toMap();
}
