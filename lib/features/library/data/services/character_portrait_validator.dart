// 校验与规范化角色头像为安全静态 PNG，供各类角色卡导入入口共用。
import 'dart:typed_data';

import 'package:nyx/core/platform/bounded_raster_image.dart';

import '../../domain/models/character_import_draft.dart';

Future<Uint8List> normalizeCharacterPortrait(Uint8List bytes) =>
    _checkRaster(() => BoundedRasterImage.normalize(bytes));

Future<void> validateCharacterPortrait(Uint8List bytes) =>
    _checkRaster<void>(() => BoundedRasterImage.validatePng(bytes));

Future<CharacterImportDraft> prepareCharacterImportPortrait(
  CharacterImportDraft draft,
) async {
  try {
    if (draft.portraitError case final issue?) {
      throw CharacterImportException(issue);
    }
    if (draft.portraitBytes case final portrait?) {
      if (draft.portraitNeedsNormalization) {
        return draft.withPortrait(await normalizeCharacterPortrait(portrait));
      }
      await validateCharacterPortrait(portrait);
    }
    return draft;
  } on CharacterImportException {
    if (!draft.portraitIsOptional) rethrow;
    return draft.withoutPortrait();
  }
}

Future<T> _checkRaster<T>(Future<T> Function() operation) async {
  try {
    return await operation();
  } on RasterImageTooLarge {
    throw const CharacterImportException(CharacterImportIssue.fileTooLarge);
  } on InvalidRasterImage {
    throw const CharacterImportException(CharacterImportIssue.invalidPortrait);
  }
}
