// 后台生成 PNG 或 CHARX：净化头像，并将已托管的声明素材放进 CHARX。
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:nyx/core/platform/local_document_save.dart';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_export.dart';
import '../../domain/models/character_import_draft.dart';
import 'character_card_encoder.dart';
import 'character_offline_assets.dart';
import 'character_portrait_validator.dart';
import 'png_character_metadata.dart';

Future<CharacterExportDocument> encodeCharacterCardPackageExport(
  CharacterCard card, {
  required Uint8List sourceDocument,
  required Uint8List? portraitBytes,
  required CharacterExportFormat format,
  Map<String, Uint8List> offlineAssets = const {},
}) async {
  final (document, portrait) = await compute(_encodePackage, (
    card: card,
    sourceDocument: sourceDocument,
    portraitBytes: portraitBytes,
    format: format,
    offlineAssets: offlineAssets,
  ));
  if (portrait != null) {
    try {
      await validateCharacterPortrait(portrait);
    } on CharacterImportException {
      throw const CharacterExportException(CharacterExportIssue.invalidPortrait);
    }
  }
  return document;
}

typedef _PackageInput = ({
  CharacterCard card,
  Uint8List sourceDocument,
  Uint8List? portraitBytes,
  CharacterExportFormat format,
  Map<String, Uint8List> offlineAssets,
});

(CharacterExportDocument, Uint8List?) _encodePackage(_PackageInput input) {
  final format = input.format;
  if (format == CharacterExportFormat.json) {
    throw const CharacterExportException(
      CharacterExportIssue.unsupportedFormat,
    );
  }
  final isPng = format == CharacterExportFormat.png;
  final originalPortrait = input.portraitBytes;
  final metadata = encodeCharacterExportMetadata(
    input.card,
    sourceDocument: input.sourceDocument,
    format: format,
    hasPortrait: isPng || originalPortrait != null,
    hostedPaths: isPng ? const <String>{} : input.offlineAssets.keys.toSet(),
  );
  if (originalPortrait == null && (isPng || metadata.charxAssetPaths.isEmpty)) {
    throw const CharacterExportException(CharacterExportIssue.missingPortrait);
  }
  final files = {_cardEntry: metadata.bytes};
  final selection = CharacterOfflineAssetSelection();
  for (final path in metadata.charxAssetPaths) {
    final asset = input.offlineAssets[path];
    if (asset == null ||
        !selection.add(path, asset) ||
        !isUsableCharacterOfflineAsset(path, asset)) {
      throw const CharacterExportException(CharacterExportIssue.unsupportedResources);
    }
    files[path] = asset;
  }
  final portraitPath = metadata.charxPortraitPath;
  final portrait = originalPortrait == null
      ? null
      : _rewritePortrait(
          originalPortrait,
          maxBytes: isPng
              ? maxLocalDocumentSaveBytes
              : maxLocalDocumentSaveBytes -
                    _storedArchiveBytes(files) -
                    _entryOverhead(portraitPath!),
          document: isPng ? metadata.bytes : null,
          useV3Keyword: metadata.cardFormat == CharacterCardFormat.v3,
        );
  if (portraitPath != null && portrait != null) {
    if (input.offlineAssets.containsKey(portraitPath) &&
        portrait.length > CharacterOfflineAssetSelection.maxEntryBytes) {
      // 手动更换的托管头像也不能在回导时让已有包内离线引用失效。
      throw const CharacterExportException(CharacterExportIssue.tooLarge);
    }
    files[portraitPath] = portrait;
  }
  return (
    (
      suggestedName: metadata.suggestedName,
      bytes: isPng ? portrait! : _encodeArchive(files),
    ),
    portrait,
  );
}

Uint8List _rewritePortrait(
  Uint8List original, {
  required int maxBytes,
  required Uint8List? document,
  required bool useV3Keyword,
}) {
  try {
    return rewriteCharacterPngForExport(
      original,
      maxBytes: maxBytes,
      document: document,
      useV3Keyword: useV3Keyword,
    );
  } on CharacterImportException catch (error) {
    throw CharacterExportException(
      error.issue == CharacterImportIssue.fileTooLarge
          ? CharacterExportIssue.tooLarge
          : CharacterExportIssue.invalidPortrait,
    );
  }
}

const _cardEntry = 'card.json';
// 计入 ZIP 末记录、预检 ASCII 文件名和每个条目的本地与中央目录头。
int _entryOverhead(String name) => 30 + 46 + 2 * name.length;
int _storedArchiveBytes(Map<String, Uint8List> files) => files.entries.fold(
  22,
  (total, entry) => total + _entryOverhead(entry.key) + entry.value.length,
);

Uint8List _encodeArchive(Map<String, Uint8List> files) {
  if (_storedArchiveBytes(files) > maxLocalDocumentSaveBytes) {
    throw const CharacterExportException(CharacterExportIssue.tooLarge);
  }
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(
      ArchiveFile.noCompress(entry.key, entry.value.length, entry.value),
    );
  }
  final bytes = ZipEncoder().encode(archive, modified: DateTime.utc(1980));
  if (bytes == null || bytes.isEmpty) {
    throw const CharacterExportException(CharacterExportIssue.invalidCard);
  }
  if (bytes.length > maxLocalDocumentSaveBytes) {
    throw const CharacterExportException(CharacterExportIssue.tooLarge);
  }
  return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
}
