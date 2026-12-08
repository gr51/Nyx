// 协调角色卡与头像文件选择、后台解析及图片解码校验。
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';

import '../../domain/models/character_import_draft.dart';
import 'character_expression_assets.dart';
import 'character_portrait_validator.dart';
import 'nyx_character_import.dart';
import 'png_character_metadata.dart';

final class CharacterImportFiles {
  const CharacterImportFiles({
    this._pick = pickLocalDocument,
    this._pickFile = pickLocalFile,
  });

  final PickLocalDocument _pick;
  final PickLocalFile _pickFile;

  Future<CharacterImportDraft?> pickCard() async {
    final LocalFile? file;
    try {
      file = await _pickFile(
        extensions: const ['png', 'json', 'charx', 'nyxcard', 'zip'],
        maxBytes: null,
      );
    } on LocalDocumentTooLarge {
      throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
    } on Exception {
      throw const CharacterImportException(CharacterImportIssue.unreadableFile);
    }
    if (file == null) return null;
    if (file.bytes.isEmpty) {
      throw const CharacterImportException(CharacterImportIssue.unreadableFile);
    }
    final CharacterImportDraft draft;
    try {
      draft = await compute(decodeNyxCharacterImport, file.bytes);
    } on CharacterImportException catch (error) {
      if (error.issue != CharacterImportIssue.unsupported) rethrow;
      final resolved = await NyxImporterRegistry.instance.resolveWithLease(
        file.name,
        file.bytes,
        accepts: (result) => result.character != null,
      );
      if (resolved == null) rethrow;
      final prepared = await prepareCharacterImportPortrait(
        resolved.result.character!,
      );
      if (!resolved.isCurrent()) rethrow;
      return prepared
          .withImportedResources(resolved.result.resources)
          .withImportLease(resolved.isCurrent);
    }
    return prepareCharacterImportPortrait(draft);
  }

  Future<Uint8List?> pickPortrait() async {
    final bytes = await _read(['png', 'jpg', 'jpeg', 'webp']);
    if (bytes == null) return null;
    if (isPng(bytes)) {
      await compute(_inspectPortrait, bytes);
      return normalizeCharacterPortrait(bytes);
    }
    return normalizeCharacterPortrait(bytes);
  }

  /// 表情立绘保留原格式，避免把大图重编码成 PNG 后超过素材上限。
  Future<Uint8List?> pickExpression() async {
    final bytes = await _read(['png', 'jpg', 'jpeg', 'webp', 'gif']);
    if (bytes == null) return null;
    if (characterExpressionImageExtension(bytes) == null) {
      throw const CharacterImportException(CharacterImportIssue.invalidPortrait);
    }
    return bytes;
  }

  Future<Uint8List?> _read(List<String> extensions) async {
    try {
      return await _pick(extensions: extensions, maxBytes: null);
    } on LocalDocumentTooLarge {
      throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
    } on Exception {
      throw const CharacterImportException(CharacterImportIssue.unreadableFile);
    }
  }
}

void _inspectPortrait(Uint8List bytes) {
  inspectCharacterPng(bytes, readMetadata: false);
}
