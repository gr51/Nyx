// 定义角色导入草稿的原始文档、头像、离线素材及导入错误类型。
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
  }) : sourceDocument = sourceDocument.asUnmodifiableView(),
       portraitBytes = portraitBytes?.asUnmodifiableView(),
       offlineAssets = Map.unmodifiable({
         for (final asset in offlineAssets.entries)
           asset.key: asset.value.asUnmodifiableView(),
       });

  final CharacterCard card;
  final Uint8List sourceDocument;
  final Uint8List? portraitBytes;
  final CharacterImportIssue? portraitError;
  final bool portraitNeedsNormalization;
  final bool portraitIsOptional;
  final Map<String, Uint8List> offlineAssets;

  CharacterImportDraft withPortrait(Uint8List bytes) =>
      _withPreparedPortrait(bytes);

  CharacterImportDraft withoutPortrait() => _withPreparedPortrait(null);

  CharacterImportDraft _withPreparedPortrait(Uint8List? bytes) =>
      CharacterImportDraft(
        card: card,
        sourceDocument: sourceDocument,
        portraitBytes: bytes,
        offlineAssets: offlineAssets,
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
