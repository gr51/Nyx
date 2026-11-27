// 读取 CHARX 根卡片、PNG 头像和明确声明的离线素材，不安装或执行包内内容。
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import 'character_archive_reader.dart';
import 'character_card_decoder.dart';
import 'character_offline_assets.dart';
import 'character_offline_image.dart';
import 'png_character_metadata.dart';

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
    final root = jsonDecode(utf8.decode(document)) as Map<String, dynamic>;
    final declarations = characterAssetDeclarations(root);
    final data = root['data'];
    final portrait = _portrait(
      data is Map<String, dynamic> ? data['assets'] : declarations,
      archive,
    );
    return CharacterImportDraft(
      card: card,
      sourceDocument: document,
      portraitBytes: portrait?.bytes,
      offlineAssets: _readOfflineAssets(declarations, archive, portrait),
    );
  } on CharacterImportException {
    rethrow;
  } catch (_) {
    throw const CharacterImportException(CharacterImportIssue.invalidCard);
  }
}

/// 选择托管头像的声明，优先名为 main 的 PNG；也用于保持现有导出投影语义。
({int index, String path})? findEmbeddedCharacterPngIcon(Object? assets) {
  if (assets is! List) return null;
  ({int index, String path})? first;
  ({int index, String path})? main;
  for (var index = 0; index < assets.length; index++) {
    final asset = assets[index];
    if (asset is! Map<String, dynamic> ||
        asset['type'] is! String ||
        (asset['type'] as String).toLowerCase() != 'icon' ||
        asset['uri'] is! String) {
      continue;
    }
    final path = embeddedCharacterAssetPath((asset['uri'] as String).trim());
    if (path == null) continue;
    checkCharacterArchivePath(path);
    final ext = asset['ext'];
    final fileName = path.split('/').last;
    final extension = ext is String && ext.trim().isNotEmpty
        ? ext.trim().replaceFirst(RegExp(r'^\.'), '').toLowerCase()
        : fileName.substring(fileName.lastIndexOf('.') + 1).toLowerCase();
    if (extension != 'png') continue;
    final icon = (index: index, path: path);
    first ??= icon;
    if (asset['name'] case final String name
        when name.toLowerCase() == 'main') {
      main ??= icon;
    }
  }
  return main ?? first;
}

typedef _ArchivePortrait = ({String path, Uint8List bytes});

_ArchivePortrait? _portrait(Object? assets, CharacterArchiveReader archive) {
  try {
    final icon = findEmbeddedCharacterPngIcon(assets);
    if (icon == null) return null;
    final portrait = archive.readFile(icon.path);
    if (portrait == null) return null;
    inspectCharacterPng(portrait, readMetadata: false);
    return (path: icon.path, bytes: portrait);
  } on CharacterImportException {
    // 根卡及 ZIP 已经预检；无效的可选图不阻止保留原文。
    return null;
  }
}

Map<String, Uint8List> _readOfflineAssets(
  Object? declarations,
  CharacterArchiveReader archive,
  _ArchivePortrait? portrait,
) {
  final selection = CharacterOfflineAssetSelection();
  final paths = declaredCharacterOfflinePaths(declarations);
  final seen = <String>{};
  // 同时保住正文可能直接引用的主头像包内键，而不只提供头像别名。
  if (portrait != null &&
      selection.canAdd(portrait.path, portrait.bytes.length) &&
      paths.contains(portrait.path) &&
      isStaticCharacterOfflineImage(portrait.path, portrait.bytes)) {
    selection.add(portrait.path, portrait.bytes);
    seen.add(portrait.path);
  }
  for (final path in paths) {
    if (selection.isFull) break;
    final size = archive.fileSize(path);
    if (size == null || !selection.canAdd(path, size) || !seen.add(path)) {
      continue;
    }
    try {
      final bytes = portrait != null && path == portrait.path
          ? portrait.bytes
          : archive.readFile(path);
      if (bytes != null && isUsableCharacterOfflineAsset(path, bytes)) {
        selection.add(path, bytes);
      }
    } on CharacterImportException {
      // 跳过读取失败的可选条目；原始声明仍随 card.json 保存。
    }
  }
  return selection.toMap();
}
