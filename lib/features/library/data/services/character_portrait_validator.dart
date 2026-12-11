// 校验与规范化角色头像为安全静态 PNG，供各类角色卡导入入口共用。
import 'dart:isolate';
import 'dart:typed_data';

import 'package:nyx/core/platform/bounded_raster_image.dart';

import '../../domain/models/character_import_draft.dart';
import 'png_character_metadata.dart';

Future<Uint8List> normalizeCharacterPortrait(Uint8List bytes) =>
    _checkRaster(() => BoundedRasterImage.normalize(bytes));

Future<void> validateCharacterPortrait(Uint8List bytes) =>
    _checkRaster<void>(() => BoundedRasterImage.validatePng(bytes));

/// 对尺寸合规的静态 PNG 在后台 isolate 校验容器并剥离角色元数据，
/// 避免整图解码与 PNG 重编码阻塞主线程；超尺寸或非 PNG 仍走规范化重编码。
Future<Uint8List> prepareCharacterPortraitBytes(Uint8List bytes) async {
  if (isPng(bytes)) {
    final stripped = await _checkRaster(
      () => Isolate.run(() => _validateAndStripPngInIsolate(bytes)),
    );
    if (stripped != null) {
      await validateCharacterPortrait(stripped);
      return stripped;
    }
  }
  return normalizeCharacterPortrait(bytes);
}

Future<CharacterImportDraft> prepareCharacterImportPortrait(
  CharacterImportDraft draft,
) async {
  try {
    if (draft.portraitError case final issue?) {
      throw CharacterImportException(issue);
    }
    if (draft.portraitBytes case final portrait?) {
      final prepared = draft.portraitNeedsNormalization
          ? await normalizeCharacterPortrait(portrait)
          : await prepareCharacterPortraitBytes(portrait);
      return draft.withPortrait(prepared);
    }
    return draft;
  } on CharacterImportException {
    if (!draft.portraitIsOptional) rethrow;
    return draft.withoutPortrait();
  }
}

Uint8List? _validateAndStripPngInIsolate(Uint8List bytes) {
  BoundedRasterImage.validateStoredPng(bytes);
  final data = ByteData.sublistView(bytes);
  final width = data.getUint32(16);
  final height = data.getUint32(20);
  if (width > BoundedRasterImage.maxDimension ||
      height > BoundedRasterImage.maxDimension ||
      width * height > BoundedRasterImage.maxPixels) {
    return null;
  }
  return rewriteCharacterPngForExport(bytes, maxBytes: bytes.length);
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
