// 验证会话独立选择、冷恢复、迟到提交和生成中的模型设置门禁。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/domain/models/chat_appearance_overrides.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _card = CharacterCard(
  id: 'synthetic',
  name: 'Synthetic',
  description: '',
  tags: [],
  openingMessage: 'Hi',
);
const _a = DirectModelTarget(
  ModelReference(providerId: 'provider-test', modelId: 'a'),
);
const _b = DirectModelTarget(
  ModelReference(providerId: 'provider-test', modelId: 'b'),
);

void main() {
  late MemoryModelConnectionRepository connections;
  late MemoryChatSessionRepository storage;
  late MemoryChatGenerationRepository transport;
  late ChatViewModel model;
  setUp(() async {
    connections = MemoryModelConnectionRepository()
      ..configuration = ModelConfiguration(
        providers: [
          ModelProvider(
            id: 'provider-test',
            name: 'Synthetic',
            baseUrl: 'https://example.invalid/v1',
            apiKey: 'test-only',
            modelIds: const ['a', 'b'],
          ),
        ],
        currentTarget: _a,
      );
    storage = MemoryChatSessionRepository();
    transport = MemoryChatGenerationRepository();
    model = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: storage,
      initialCharacter: _card,
    );
    await model.ready;
    await model.flush();
  });
  tearDown(() async {
    model.dispose();
    await model.flush();
    await transport.dispose();
  });

  test('two sessions isolate settings, new session defaults and global is unchanged', () async {
    final id = model.sessionId!;
    expect(model.setModelTarget(model.captureSettings()!, _b), isTrue);
    final appearance = ChatAppearanceOverrides(readingSize: 17);
    await model.setAppearance(model.captureSettings()!, appearance);
    model.newSession();
    expect(model.currentSession!.modelTarget, isNull);
    expect(model.currentSession!.appearanceOverrides, isNull);
    model.openSession(id);
    expect(model.currentSession!.modelTarget, _b);
    expect(model.currentSession!.appearanceOverrides, appearance);
    expect(connections.configuration.currentTarget, _a);
    expect(connections.saveAttempts, 0);
    expect(connections.fetchAttempts, 0);
    await model.flush();
    final cold = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: storage,
    );
    await cold.ready;
    cold.openSession(id);
    expect(cold.currentSession!.modelTarget, _b);
    expect(cold.currentSession!.appearanceOverrides, appearance);
    cold.dispose();
    await cold.flush();
    model.setModelTarget(model.captureSettings()!, null);
    await model.setAppearance(model.captureSettings()!, null);
    expect(model.currentSession!.modelTarget, isNull);
    expect(model.currentSession!.appearanceOverrides, isNull);
  });

  test('A to B to A invalidates the original selection token', () {
    final token = model.captureSettings()!;
    model.newSession();
    model.openSession(token.sessionId);
    expect(model.setModelTarget(token, _b), isFalse);
    expect(model.currentSession!.modelTarget, isNull);
  });

  test(
    'model choices do not call generation and are blocked during generation',
    () async {
      model.setModelTarget(model.captureSettings()!, _b);
      expect(transport.calls, isEmpty);
      expect(model.send('synthetic prompt'), isTrue);
      expect(model.setModelTarget(model.captureSettings()!, _a), isFalse);
      await Future<void>.delayed(Duration.zero);
      await model.flush();
      await Future<void>.delayed(Duration.zero);
      expect(transport.calls.single.connection.modelId, 'b');
      model.stop();
    },
  );

  Future<void> tick() async {
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  test(
    'unchanged settings do not add revisions or configuration writes',
    () async {
      final session = model.currentSession!;
      final initialRevision = session.revision;
      expect(model.setModelTarget(model.captureSettings()!, null), isTrue);
      expect(await model.setAppearance(model.captureSettings()!, null), isTrue);
      expect(session.revision, initialRevision);
      model.setModelTarget(model.captureSettings()!, _b);
      await model.setAppearance(
        model.captureSettings()!,
        ChatAppearanceOverrides(readingSize: 17),
      );
      await model.flush();
      final changedRevision = session.revision;
      final saves = storage.saveAttempts;
      expect(model.setModelTarget(model.captureSettings()!, _b), isTrue);
      expect(
        await model.setAppearance(
          model.captureSettings()!,
          ChatAppearanceOverrides(readingSize: 17),
        ),
        isTrue,
      );
      expect(session.revision, changedRevision);
      expect(storage.saveAttempts, saves);
      expect(connections.saveAttempts, 0);
    },
  );

  test('appearance rejects stale snapshots during acceptance then permits fresh edits', () async {
    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    storage.saveBarrier = gate.future;
    model.setDraft('synthetic prompt');
    expect(model.send(model.draft), isTrue);
    await tick();
    expect(transport.calls, isEmpty);
    model.stop();
    expect(model.busy, isFalse);
    expect(model.canChangeModel, isFalse);
    expect(model.setModelTarget(model.captureSettings()!, _b), isFalse);
    final appearance = ChatAppearanceOverrides(readingSize: 18);
    final changed = model.setAppearance(model.captureSettings()!, appearance);
    expect(model.currentSession!.appearanceOverrides, isNull);
    expect(storage.writes.last.appearanceOverrides, isNull);
    storage.saveBarrier = null;
    gate.complete();
    expect(await changed, isFalse);
    await model.flush();
    expect(model.canChangeAppearance, isTrue);
    expect(model.currentSession!.appearanceOverrides, isNull);
    expect(await model.setAppearance(model.captureSettings()!, appearance), isTrue);
    await model.flush();
    expect(storage.records[model.sessionId]!.appearanceOverrides, appearance);
    expect(model.canChangeModel, isTrue);
    expect(transport.calls, isEmpty);
  });

  test(
    'failed acceptance rejects pending appearance and saves no tentative turn',
    () async {
      final id = model.sessionId!;
      final gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      storage.saveBarrier = gate.future;
      storage.failSave = true;
      model.setDraft('synthetic prompt');
      model.send(model.draft);
      await tick();
      final changed = model.setAppearance(
        model.captureSettings()!,
        ChatAppearanceOverrides(readingSize: 18),
      );
      gate.complete();
      expect(await changed, isFalse);
      await model.flush();
      expect(model.currentSession!.appearanceOverrides, isNull);
      expect(model.turns, isEmpty);
      expect(model.draft, 'synthetic prompt');
      expect(transport.calls, isEmpty);
      storage.saveBarrier = null;
      storage.failSave = false;
      expect(await model.retrySave(), isTrue);
      expect(storage.records[id]!.appearanceOverrides, isNull);
      expect(storage.records[id]!.turns, isEmpty);
    },
  );

  test(
    'switching A to B to A invalidates an appearance waiting for acceptance',
    () async {
      final token = model.captureSettings()!;
      final gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      storage.saveBarrier = gate.future;
      model.send('synthetic prompt');
      await tick();
      final changed = model.setAppearance(
        token,
        ChatAppearanceOverrides(readingSize: 18),
      );
      model.newSession();
      model.openSession(token.sessionId);
      storage.saveBarrier = null;
      gate.complete();
      expect(await changed, isFalse);
      await model.flush();
      expect(
        model.sessions.every((s) => s.appearanceOverrides == null),
        isTrue,
      );
      expect(transport.calls, isEmpty);
    },
  );

  test('retry keeps its historical model but a new send uses the new session choice', () async {
    model.setModelTarget(model.captureSettings()!, _b);
    model.send('first');
    await tick();
    transport.calls.single.text('synthetic partial reply');
    await tick();
    model.stop();
    model.setModelTarget(model.captureSettings()!, _a);
    expect(model.retryLast(), isTrue);
    await tick();
    expect(transport.calls.last.connection.modelId, 'b');
    transport.calls.last.text('synthetic answer');
    transport.calls.last.finish();
    await tick();
    model.setDraft('new prompt');
    model.send(model.draft);
    await tick();
    expect(transport.calls.last.connection.modelId, 'a');
    expect(connections.configuration.currentTarget, _a);
    expect(connections.saveAttempts, 0);
    model.stop();
  });

  test(
    'a missing explicit model does not silently fall back to global',
    () async {
      model.setModelTarget(
        model.captureSettings()!,
        const DirectModelTarget(
          ModelReference(providerId: 'provider-test', modelId: 'removed'),
        ),
      );
      model.setDraft('synthetic draft');
      expect(model.send(model.draft), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(transport.calls, isEmpty);
      expect(model.draft, 'synthetic draft');
      expect(model.currentSession!.modelTarget, isNotNull);
    },
  );
}
