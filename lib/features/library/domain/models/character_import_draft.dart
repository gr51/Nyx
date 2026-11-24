// 定义待确认的角色导入草稿、原始文档与头像数据及导入错误类型。
import 'dart:typed_data';

import 'character_card.dart';

final class CharacterImportDraft {
  CharacterImportDraft({
    required this.card,
    required Uint8List sourceDocument,
    Uint8List? portraitBytes,
  }) : sourceDocument = sourceDocument.asUnmodifiableView(),
       portraitBytes = portraitBytes?.asUnmodifiableView();

  final CharacterCard card;
  final Uint8List sourceDocument;
  final Uint8List? portraitBytes;

  CharacterImportDraft withPortrait(Uint8List bytes) => CharacterImportDraft(
    card: card,
    sourceDocument: sourceDocument,
    portraitBytes: bytes,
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
