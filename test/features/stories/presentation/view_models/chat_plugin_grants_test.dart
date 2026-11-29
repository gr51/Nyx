// 验证插件授权仅对精确包版本和当前会话生效，落盘失败与迟到租约不能激活插件。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_plugin_grant.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _card = CharacterCard(
  id: 'plugin-test-card',
  name: '合成角色',
  description: '',
  tags: [],
  openingMessage: '',
);
final _grant = ChatPluginGrant(
  id: 'draft_counter',
  digest: 'a' * 64,
  capabilities: ['ui.render', 'chat.read', 'storage.local'],
);

void main() {
  test('授权保持不可变、冷恢复与中断恢复透传，精确摘要不自动绑定改版', () {
    final session =
        ChatSession(_card, id: 'session-plugin', now: DateTime.utc(2026))
          ..pluginGrants = [_grant];
    session.appendTurn(const ChatTurn(id: 'turn-plugin', userText: '合成输入'));
    final bytes = ChatSessionMapper.encodeBytes(session.snapshot());
    final restored = ChatSessionMapper.decode(bytes, fileId: session.id);
    expect(restored.pluginGrants, [_grant]);
    expect(restored.wasInterrupted, isTrue);
    expect(ChatSession.fromSnapshot(restored).snapshot().pluginGrants, [
      _grant,
    ]);
    expect(() => restored.pluginGrants.clear(), throwsUnsupportedError);
    expect(() => _grant.capabilities.clear(), throwsUnsupportedError);
    expect(
      restored.pluginGrants.contains(
        ChatPluginGrant(
          id: _grant.id,
          digest: 'b' * 64,
          capabilities: _grant.capabilities,
        ),
      ),
      isFalse,
    );
  });

  for (final mutate in <String, void Function(Map<String, dynamic>)>{
    '重复插件ID': (d) => (d['pluginGrants'] as List).add(d['pluginGrants'][0]),
    '非摘要版本': (d) => d['pluginGrants'][0]['digest'] = 'latest',
    '重复能力': (d) =>
        d['pluginGrants'][0]['capabilities'] = ['ui.render', 'ui.render'],
    '未实现能力': (d) => d['pluginGrants'][0]['capabilities'] = ['variables.write'],
    '任意字段': (d) => d['pluginGrants'][0]['script'] = 'not allowed',
    '越界ID': (d) => d['pluginGrants'][0]['id'] = '../outside',
  }.entries) {
    test('会话授权严格拒绝${mutate.key}', () {
      final session = ChatSession(
        _card,
        id: 'session-plugin',
        now: DateTime.utc(2026),
      )..pluginGrants = [_grant];
      final document = jsonDecode(
        utf8.decode(ChatSessionMapper.encodeBytes(session.snapshot())),
      ) as Map<String, dynamic>;
      mutate.value(document);
      expect(
        () => ChatSessionMapper.decode(
          utf8.encode(jsonEncode(document)),
          fileId: session.id,
        ),
        throwsA(isA<ChatSessionFailure>()),
      );
    });
  }

  late MemoryChatSessionRepository storage;
  late MemoryChatGenerationRepository generation;
  late ChatViewModel model;
  setUp(() async {
    storage = MemoryChatSessionRepository();
    generation = MemoryChatGenerationRepository();
    model = ChatViewModel(
      connections: MemoryModelConnectionRepository(),
      generation: generation,
      sessions: storage,
      initialCharacter: _card,
    );
    await model.ready;
    await model.flush();
  });
  tearDown(() async {
    storage.saveBarrier = null;
    model.dispose();
    await model.flush();
    await generation.dispose();
  });

  test('backup freeze drains pending grants and invalidates late authorization', () async {
    final token = model.captureSettings()!;
    final gate = Completer<void>();
    final started = Completer<void>();
    storage.beforeSave = (_) async {
      if (!started.isCompleted) {
        started.complete();
        await gate.future;
      }
    };
    final saving = model.setPluginGrants(token, [_grant]);
    await started.future;
    model.pauseForBackup();
    final draining = model.drainForBackup();
    expect(await model.setPluginGrants(token, []), isFalse);
    gate.complete();
    expect(await saving, isFalse);
    await draining;
    expect(storage.records[token.sessionId]!.pluginGrants, [_grant]);
    expect(model.isPluginGrantActive(token, _grant), isFalse);
    final count = storage.saveAttempts;
    model.retireAfterRestore();
    model.dispose();
    expect(await model.flush(), isFalse);
    expect(storage.saveAttempts, count);
  });

  test('授权保存前零激活，失败回滚，不生成请求', () async {
    final token = model.captureSettings()!;
    final gate = Completer<void>();
    storage.saveBarrier = gate.future;
    storage.failSave = true;
    final result = model.setPluginGrants(token, [_grant]);
    expect(model.isPluginGrantActive(token, _grant), isFalse);
    expect(model.canSend, isFalse);
    expect(model.canChangeResources, isFalse);
    gate.complete();
    expect(await result, isFalse);
    expect(model.currentSession!.pluginGrants, isEmpty);
    expect(model.isPluginGrantActive(token, _grant), isFalse);
    expect(generation.calls, isEmpty);
    storage.failSave = false;
  });

  test('A/B授权隔离、A→B→A旧租约失效，停用后不再授权', () async {
    final token = model.captureSettings()!;
    expect(await model.setPluginGrants(token, [_grant]), isTrue);
    expect(model.isPluginGrantActive(token, _grant), isTrue);
    expect(storage.records[token.sessionId]!.pluginGrants, [_grant]);
    model.newSession();
    expect(model.currentSession!.pluginGrants, isEmpty);
    expect(model.isPluginGrantActive(token, _grant), isFalse);
    model.openSession(token.sessionId);
    expect(model.isPluginGrantActive(token, _grant), isFalse);
    final fresh = model.captureSettings()!;
    expect(model.isPluginGrantActive(fresh, _grant), isTrue);
    expect(await model.setPluginGrants(fresh, []), isTrue);
    expect(model.isPluginGrantActive(fresh, _grant), isFalse);
    expect(generation.calls, isEmpty);
  });
}
