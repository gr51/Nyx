// 从全局和角色权威仓储读取各自的只读变量表，不合并或写回作用域。
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_variable_repository.dart';

import '../../domain/variables/global_variable_repository.dart';
import '../../domain/variables/variable_address.dart';
import '../../domain/variables/variable_values.dart';

typedef ChatSharedVariables = ({
  VariableValues? global,
  VariableValues? character,
});

final class ChatSharedVariableReader {
  const ChatSharedVariableReader({this.global, this.characters});

  final GlobalVariableRepository? global;
  final CharacterVariableRepository? characters;

  Future<ChatSharedVariables> load(CharacterCard card) async {
    final globalValues = _loadGlobal();
    final characterValues = _loadCharacter(card);
    return (global: await globalValues, character: await characterValues);
  }

  Future<VariableValues?> _loadGlobal() async {
    try {
      return (await global?.load())?.values[VariableAddress.global()];
    } catch (_) {
      // A broken optional table is unavailable, not an empty authoritative one.
      return null;
    }
  }

  Future<VariableValues?> _loadCharacter(CharacterCard card) async {
    if (!card.isLibraryManaged) return null;
    try {
      final owner = await characters?.openVariableOwner(card.id);
      return (await owner?.load())?.values[VariableAddress.character(card.id)];
    } catch (_) {
      return null;
    }
  }
}
