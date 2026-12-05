// 为回收站接线测试提供支持原 ID 恢复的内存角色仓库，复现冲突与幂等语义。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/data/services/character_card_document_editor.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';

import 'memory_character_repository.dart';

final class MemoryRestorableCharacterRepository
    extends MemoryCharacterRepository
    implements RestorableCharacterRepository {
  @override
  Future<SavedCharacter> restoreCard(
    String id,
    Uint8List sourceDocument, {
    Uint8List? portraitBytes,
    Map<String, Uint8List> offlineAssets = const {},
    Map<String, List<int>> nativeScriptFiles = const {},
  }) async {
    final bytes = Uint8List.fromList(sourceDocument);
    final root = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final embeddedId = root['id'];
    if (embeddedId is String && embeddedId != id) {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    }
    final card = decodeCharacterDocument(bytes, id: id);
    final existing = cards[id];
    if (existing != null && !removed.contains(id)) {
      if (!sameEditableCharacter(existing, card)) {
        throw const CharacterSaveException(CharacterSaveIssue.conflict);
      }
      // 同内容重试只确认结果，不重复写入。
      return (card: existing, added: false);
    }
    saveAttempts++;
    if (failSave) throw const FormatException('test save failure');
    removed.remove(id);
    cards[id] = card.frozen();
    return (card: cards[id]!, added: true);
  }
}
