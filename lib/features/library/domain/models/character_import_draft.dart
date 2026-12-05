// 定义角色导入草稿的原文、头像、被动素材、独立原生脚本文件及错误类型。
import 'dart:typed_data';

import 'character_card.dart';

final class CharacterImportDraft {
  CharacterImportDraft({
    required this.card,
    required Uint8List sourceDocument,
    Uint8List? portraitBytes,
    this.portraitError,
    this.portraitNeedsNormalization = false,
    this.portraitIsOptional = false,
    Map<String, Uint8List> offlineAssets = const {},
    Map<String, List<int>> nativeScriptFiles = const {},
  }) : sourceDocument = sourceDocument.asUnmodifiableView(),
       portraitBytes = portraitBytes?.asUnmodifiableView(),
       offlineAssets = Map.unmodifiable({
         for (final asset in offlineAssets.entries)
           asset.key: asset.value.asUnmodifiableView(),
       }),
       nativeScriptFiles = Map.unmodifiable({
         for (final file in nativeScriptFiles.entries)
           file.key: List<int>.unmodifiable(file.value),
       });

  final CharacterCard card;
  final Uint8List sourceDocument;
  final Uint8List? portraitBytes;
  final CharacterImportIssue? portraitError;
  final bool portraitNeedsNormalization;
  final bool portraitIsOptional;
  final Map<String, Uint8List> offlineAssets;
  final Map<String, List<int>> nativeScriptFiles;

  CharacterImportDraft withPortrait(Uint8List bytes) =>
      _withPreparedPortrait(bytes);

  CharacterImportDraft withoutPortrait() => _withPreparedPortrait(null);

  CharacterImportDraft _withPreparedPortrait(Uint8List? bytes) =>
      CharacterImportDraft(
        card: card,
        sourceDocument: sourceDocument,
        portraitBytes: bytes,
        offlineAssets: offlineAssets,
        nativeScriptFiles: nativeScriptFiles,
      );
}

enum CharacterImportIssue {
  unsupported,
  missingCardMetadata,
  invalidCard,
  invalidPortrait,
  fileTooLarge,
  unreadableFile,
}

final class CharacterImportException implements Exception {
  const CharacterImportException(this.issue);

  final CharacterImportIssue issue;
}
