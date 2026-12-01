// 协调角色卡与头像文件选择、后台解析及图片解码校验。
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:nyx/core/platform/local_documents.dart';

import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import 'character_card_decoder.dart';
import 'character_expression_assets.dart';
import 'character_portrait_validator.dart';
import 'charx_character_decoder.dart';
import 'png_character_metadata.dart';

final class CharacterImportFiles {
  const CharacterImportFiles({this._pick = pickLocalDocument});

  final PickLocalDocument _pick;

  Future<CharacterImportDraft?> pickCard() async {
    final bytes = await _read(['png', 'json', 'charx', 'nyxcard']);
    if (bytes == null) return null;
    return prepareCharacterImportPortrait(await compute(_decode, bytes));
  }

  Future<Uint8List?> pickPortrait() async {
    final bytes = await _read(['png', 'jpg', 'jpeg', 'webp']);
    if (bytes == null) return null;
    if (isPng(bytes)) {
      await compute(_inspectPortrait, bytes);
      await validateCharacterPortrait(bytes);
      return bytes;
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
      return await _pick(extensions: extensions, maxBytes: maxCardFileBytes);
    } on LocalDocumentTooLarge {
      throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
    } on Exception {
      throw const CharacterImportException(CharacterImportIssue.unreadableFile);
    }
  }
}

CharacterImportDraft _decode(Uint8List bytes) => isCharacterArchive(bytes)
    ? decodeCharacterArchive(bytes)
    : decodeCharacterFile(bytes);

void _inspectPortrait(Uint8List bytes) {
  inspectCharacterPng(bytes, readMetadata: false);
}
