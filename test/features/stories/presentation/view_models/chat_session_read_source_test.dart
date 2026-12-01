// 验证只读租约冻结返回值，并在会话切换、备份冻结和恢复退役时撤销。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/chat_session_read_source.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_plugin_read_context.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _card = CharacterCard(
  id: 'read-source', name: 'Read fixture', description: '', tags: [],
  openingMessage: '',
);

void main() {
  late ChatViewModel model;
  late ChatSessionReadSource source;
  late MemoryChatGenerationRepository generation;
  setUp(() async {
    final sessions = MemoryChatSessionRepository();
    for (final id in ['session-a', 'session-b']) {
      final session = ChatSession(_card, id: id, now: DateTime.utc(2026));
      session.appendTurn(ChatTurn(id: 'turn-$id', userText: id,
          assistantText: 'saved answer', status: ChatTurnStatus.complete));
      sessions.records[id] = session.snapshot();
    }
    generation = MemoryChatGenerationRepository();
    model = ChatViewModel(
      connections: MemoryModelConnectionRepository(),
      generation: generation,
      sessions: sessions,
    );
    source = model;
    await model.ready;
  });
  tearDown(() async {
    model.dispose();
    await generation.dispose();
  });

  test('capture needs a selection and keeps activation stable across draft edits', () async {
    // 冷启动会恢复最近会话；空目录模型用于验证没有选中项时不能捕获。
    final idle = ChatViewModel(
      connections: MemoryModelConnectionRepository(),
      generation: generation,
      sessions: MemoryChatSessionRepository(),
    );
    await idle.ready;
    expect(source.captureReadSession(), isNotNull);
    expect(idle.captureReadSession(), isNull);
    idle.dispose();
    await idle.flush();
    model.openSession('session-a');
    final lease = source.captureReadSession()!;
    final before = lease.readSession()!;
    model.setDraft('new draft');
    expect(lease.isCurrent, isTrue);
    expect(source.captureReadSession()!.activation, same(lease.activation));
    expect(before.draft, isEmpty);
    expect(lease.readSession()!.draft, 'new draft');
    expect(() => before.turns.clear(), throwsUnsupportedError);
    expect(() => lease.readVariables()!.values.clear(), throwsUnsupportedError);
    final context = buildPluginChatContext(before, dark: true);
    expect(context['theme'], 'dark');
    expect(context['turns'], [
      {'id': 'turn-session-a', 'userText': 'session-a',
       'assistantText': 'saved answer', 'status': 'complete'},
    ]);
  });

  test('switching away and back never reactivates the old lease', () {
    model.openSession('session-a');
    final lease = source.captureReadSession()!;
    model.openSession('session-b');
    expect(lease.readSession(), isNull);
    expect(lease.readVariables(), isNull);
    model.openSession('session-a');
    expect(lease.isCurrent, isFalse);
    final replacement = source.captureReadSession()!;
    expect(replacement.isCurrent, isTrue);
    expect(replacement.activation, isNot(same(lease.activation)));
    expect(replacement.sessionId, 'session-a');
  });

  test('backup pause and restore retirement revoke captured readers', () async {
    model.openSession('session-a');
    final lease = source.captureReadSession()!;
    model.pauseForBackup();
    expect(source.captureReadSession(), isNull);
    expect(lease.readSession(), isNull);
    expect(lease.readVariables(), isNull);
    await model.resumeAfterBackup();
    final resumed = source.captureReadSession()!;
    expect(lease.isCurrent, isFalse);
    expect(resumed.activation, isNot(same(lease.activation)));
    model.retireAfterRestore();
    await model.resumeAfterBackup();
    expect(resumed.readSession(), isNull);
    expect(source.captureReadSession(), isNull);
  });

  test('disposed owner invalidates readers before further access', () {
    model.openSession('session-a');
    final lease = source.captureReadSession()!;
    model.dispose();
    expect(lease.readSession(), isNull);
    expect(lease.readVariables(), isNull);
    expect(source.captureReadSession(), isNull);
  });
}
