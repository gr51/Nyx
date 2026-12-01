// 验证群聊提示词与变量视图的角色作用域跟随当前发言成员。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/repositories/character_variable_repository.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_group.dart';
import 'package:nyx/features/stories/domain/variables/variable_address.dart';
import 'package:nyx/features/stories/domain/variables/variable_document_owner.dart';
import 'package:nyx/features/stories/domain/variables/variable_snapshot.dart';
import 'package:nyx/features/stories/domain/variables/variable_values.dart';
import 'package:nyx/features/stories/domain/variables/variable_write_port.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _sessionId = 'session-group-scope';
const _mainId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _bobId = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

void main() {
  test('发言成员的角色变量进入提示词和变量视图', () async {
    final main = const CharacterCard(
      id: _mainId,
      name: '主角',
      description: '主角描述',
      tags: [],
      openingMessage: '',
      systemPrompt: 'MAIN=<%= getvar("character.affection") %>',
    ).withSource(TestCharacterSource.imported);
    final bob = const CharacterCard(
      id: _bobId,
      name: 'Bob',
      description: 'Bob 描述',
      tags: [],
      openingMessage: '',
      systemPrompt: 'BOB=<%= getvar("character.affection") %>',
    ).withSource(TestCharacterSource.imported);
    final storage = MemoryChatSessionRepository();
    storage.records[_sessionId] =
        storageSnapshot(
          id: _sessionId,
          character: main,
          opening: '',
          draft: '继续旅途',
          turns: const [],
        ).copyWith(
          group: ChatGroup(
            members: [
              ChatGroupMember(character: main),
              ChatGroupMember(character: bob),
            ],
            turnMode: ChatGroupTurnMode.manual,
            manualSpeakerId: _bobId,
          ),
        );
    final generation = MemoryChatGenerationRepository();
    final model = ChatViewModel(
      connections: MemoryModelConnectionRepository()
        ..connection = const ModelConnection(
          baseUrl: 'https://example.invalid/v1',
          apiKey: 'synthetic-test-key',
          modelId: 'group-scope-model',
        ),
      generation: generation,
      sessions: storage,
      characters: _CharacterVariables({
        _mainId: {'affection': 1},
        _bobId: {'affection': 7},
      }),
    );
    addTearDown(() async {
      model.dispose();
      await generation.dispose();
    });
    await model.ready;
    model.openSession(_sessionId);
    await model.refreshActiveVariables();
    final session = model.currentSession!;
    expect(session.promptCharacter.id, _bobId);

    final snapshot = model.readActiveVariableSnapshot(_sessionId)!;
    expect(snapshot.values[VariableAddress.character(_bobId)]?.entries, {
      'affection': 7,
    });
    expect(snapshot.values[VariableAddress.character(_mainId)], isNull);

    final request = model.capturePromptPreview()!;
    final preview = await model.previewCurrentRequest(request);
    expect(preview, isNotNull);
    expect(preview!.requestText, contains('BOB=7'));
    expect(preview.requestText, isNot(contains('BOB=1')));
  });
}

/// 只需要按角色 ID 返回权威变量文档的仓库替身。
final class _CharacterVariables extends Fake
    implements CharacterRepository, CharacterVariableRepository {
  _CharacterVariables(this.values);

  final Map<String, Map<String, Object?>> values;

  @override
  Future<VariableDocumentOwner> openVariableOwner(String characterId) async =>
      _CharacterOwner(
        VariableSnapshot.fromValues(
          revision: 0,
          values: {
            VariableAddress.character(characterId): VariableValues(
              values[characterId] ?? const {},
            ),
          },
        ),
      );
}

final class _CharacterOwner implements VariableDocumentOwner {
  _CharacterOwner(this.snapshot);

  final VariableSnapshot snapshot;

  @override
  Future<VariableSnapshot> load() async => snapshot;

  @override
  Future<int?> write({
    required int expectedRevision,
    required VariableWriteOperation operation,
    required String digest,
    required VariableWriteLease lease,
  }) async => null;
}
