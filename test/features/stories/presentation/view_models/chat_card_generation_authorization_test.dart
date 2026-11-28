// 验证角色卡生成的一次性授权、持久化屏障、原始提示和按操作撤销。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _card = CharacterCard(
  id: 'generation-fixture',
  name: 'Test character',
  description: 'Character prompt',
  openingMessage: 'Opening line',
  tags: [],
);
const _rawMessage = ChatMessage(role: ChatMessageRole.user, content: 'Raw');
const _systemMessage = ChatMessage(
  role: ChatMessageRole.system,
  content: 'Raw system',
);
const _connection = ModelConnection(
  baseUrl: 'https://example.invalid/v1',
  apiKey: 'fixture',
  modelId: 'test-model',
);

void main() {
  late ChatViewModel model;
  late MemoryChatGenerationRepository generation;
  late MemoryChatSessionRepository sessions;
  late MemoryModelConnectionRepository connections;
  late _Source source;
  final interrupted = _failsWith(ChatFailureKind.interrupted);

  setUp(() async {
    source = _Source();
    generation = MemoryChatGenerationRepository();
    connections = MemoryModelConnectionRepository()..connection = _connection;
    final now = DateTime.utc(2026);
    sessions = MemoryChatSessionRepository()
      ..records['a'] = ChatSessionSnapshot(
        id: 'a',
        character: _card,
        opening: 'Opening line',
        createdAt: now,
        updatedAt: now,
        revision: 1,
        draft: 'Unsent draft',
        turns: const [
          ChatTurn(
            id: 'previous',
            userText: 'History question',
            assistantText: 'History answer',
            status: ChatTurnStatus.complete,
          ),
        ],
      )
      ..records['b'] = ChatSessionSnapshot(
        id: 'b',
        character: _card,
        opening: '',
        createdAt: now,
        updatedAt: now,
        revision: 1,
        turns: const [],
      );
    model = ChatViewModel(
      connections: connections,
      generation: generation,
      sessions: sessions,
      checkpointInterval: const Duration(minutes: 1),
      nativePluginPrompts: () =>
          throw StateError('must not run native plugins'),
    );
    await model.ready;
    model.openSession('a');
    expect(await model.flush(), isTrue);
  });

  tearDown(() async {
    source.revoke();
    model.dispose();
    await model.flush();
    await generation.dispose();
  });

  ChatCardGenerationAuthorization? authorize({
    _Source? from,
    String? input,
    List<ChatMessage>? raw,
    DateTime? deadline,
  }) {
    final origin = from ?? source;
    return model.authorizeCardGeneration(
      token: model.captureSettings()!,
      expectedRevision: model.currentSession!.revision,
      input: input,
      rawMessages: input == null ? raw ?? const [_rawMessage] : null,
      deadline: deadline ?? DateTime.now().add(const Duration(seconds: 5)),
      isSourceCurrent: () => origin.current,
      sourceRevoked: origin.revoked.future,
    );
  }

  test(
    'raw uses the approved ordered text only and has no chat effects',
    () async {
      final prompts = [_systemMessage, _rawMessage];
      final authorization = authorize(raw: prompts)!;
      prompts.clear();
      final revision = model.currentSession!.revision;
      final saves = sessions.saveAttempts;
      final cursor = List.of(model.currentSession!.routingCursors);
      final operation = model.startCardGeneration(authorization)!;
      expect(model.busy, isTrue);
      expect(model.startCardGeneration(authorization), isNull);
      await _until(() => generation.calls.length == 1);
      final call = generation.calls.single;
      expect(call.connection.modelId, _connection.modelId);
      expect(call.messages.map((m) => (m.role, m.content)), [
        (ChatMessageRole.system, 'Raw system'),
        (ChatMessageRole.user, 'Raw'),
      ]);
      call.reasoning('private');
      call.text('result ');
      call.text('text');
      call.finish();
      expect(await operation.result, 'result text');
      expect(model.busy, isFalse);
      expect(model.startCardGeneration(authorization), isNull);
      expect(model.currentSession!.revision, revision);
      expect(model.currentSession!.routingCursors, cursor);
      expect(model.turns.single.id, 'previous');
      expect(model.draft, 'Unsent draft');
      expect(model.completedReplySerial, 0);
      expect(model.currentSession!.pluginGrants, isEmpty);
      expect(sessions.records['a']!.pluginGrants, isEmpty);
      expect(sessions.saveAttempts, saves);
    },
  );

  test(
    'preset uses session assembly and does not return partial text',
    () async {
      final operation = model.startCardGeneration(
        authorize(input: 'Approved user input')!,
      )!;
      await _until(() => generation.calls.length == 1);
      final call = generation.calls.single;
      expect(
        call.messages.map((m) => m.content).join('\n'),
        allOf(contains('History answer'), contains('Approved user input')),
      );
      final result = expectLater(
        operation.result,
        _failsWith(ChatFailureKind.length),
      );
      call.text('partial');
      call.finish(ChatFinishReason.length);
      await result;
      expect(model.turns.single.id, 'previous');
      expect(model.draft, 'Unsent draft');
    },
  );

  for (final failSave in [false, true]) {
    test(
      'route admission waits for the save barrier (failure=$failSave)',
      () async {
        final gate = Completer<void>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        sessions.saveBarrier = gate.future;
        sessions.failSave = failSave;
        model.setDraft('Dirty draft');
        final saves = sessions.saveAttempts;
        final configLoads = connections.loadAttempts;
        final operation = model.startCardGeneration(authorize()!)!;
        final failed = failSave
            ? expectLater(operation.result, interrupted)
            : null;
        await _until(() => sessions.saveAttempts > saves);
        expect(connections.loadAttempts, configLoads);
        expect(generation.calls, isEmpty);
        gate.complete();
        if (failed != null) {
          await failed;
          expect(generation.calls, isEmpty);
          sessions.failSave = false;
        } else {
          await _until(() => generation.calls.length == 1);
          expect(sessions.records['a']!.draft, 'Dirty draft');
          generation.calls.single
            ..text('saved first')
            ..finish();
          expect(await operation.result, 'saved first');
        }
      },
    );
  }

  test(
    'revocation releases result while a stale route read is pending',
    () async {
      final gate = Completer<ModelConfiguration>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete(connections.configuration);
      });
      connections.configurationLoadBarrier = gate.future;
      final configLoads = connections.loadAttempts;
      final operation = model.startCardGeneration(authorize()!)!;
      final result = expectLater(operation.result, interrupted);
      await _until(() => connections.loadAttempts > configLoads);
      source.revoke();
      await result;
      expect(model.busy, isFalse);
      final nextSource = _Source();
      addTearDown(nextSource.revoke);
      final next = authorize(from: nextSource)!;
      expect(model.startCardGeneration(next), isNull);
      gate.complete(connections.configuration);
      await Future<void>.delayed(Duration.zero);
      expect(generation.calls, isEmpty);
      final nextOperation = model.startCardGeneration(next)!;
      final nextResult = expectLater(nextOperation.result, interrupted);
      await _until(() => generation.calls.length == 1);
      operation.cancel();
      expect(generation.calls.single.cancellations, 0);
      nextOperation.cancel();
      await nextResult;
      expect(generation.calls.single.cancellations, greaterThan(0));
    },
  );

  test('backup cancels and drains a running transport', () async {
    final oldApproval = authorize()!;
    final operation = model.startCardGeneration(authorize()!)!;
    final result = expectLater(operation.result, interrupted);
    await _until(() => generation.calls.length == 1);
    model.pauseForBackup();
    expect(generation.calls.single.cancellations, greaterThan(0));
    await result;
    await model.drainForBackup();
    await model.resumeAfterBackup();
    expect(model.startCardGeneration(oldApproval), isNull);
    oldApproval.revoke();
  });

  test(
    'approval cannot cross owners or outlive its approved revision',
    () async {
      final approval = authorize()!;
      final other = ChatViewModel(
        connections: connections,
        generation: generation,
        sessions: sessions,
      );
      addTearDown(other.dispose);
      await other.ready;
      other.openSession('a');
      expect(other.currentSession!.revision, model.currentSession!.revision);
      expect(other.startCardGeneration(approval), isNull);
      model.setDraft('Changed after approval');
      expect(model.startCardGeneration(approval), isNull);
      expect(generation.calls, isEmpty);
    },
  );

  test('source revocation stops transport and discards late output', () async {
    final operation = model.startCardGeneration(authorize()!)!;
    final result = expectLater(operation.result, interrupted);
    await _until(() => generation.calls.length == 1);
    final call = generation.calls.single;
    call.text('uncommitted');
    source.revoke();
    await result;
    expect(call.cancellations, greaterThan(0));
    call.text('late');
    call.finish();
    expect(model.turns.single.assistantText, 'History answer');
  });

  test(
    'switching away cancels transport and returning does not revive approval',
    () async {
      final authorization = authorize()!;
      final operation = model.startCardGeneration(authorization)!;
      final result = expectLater(operation.result, interrupted);
      await _until(() => generation.calls.length == 1);
      model.openSession('b');
      expect(generation.calls.single.cancellations, greaterThan(0));
      model.openSession('a');
      await result;
      expect(model.startCardGeneration(authorization), isNull);
      expect(generation.calls, hasLength(1));
    },
  );

  test('expired deadlines cannot grant or finish an operation', () async {
    expect(authorize(deadline: DateTime.now()), isNull);
    final gate = Completer<ModelConfiguration>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete(connections.configuration);
    });
    connections.configurationLoadBarrier = gate.future;
    final operation = model.startCardGeneration(
      authorize(
        deadline: DateTime.now().add(const Duration(milliseconds: 250)),
      )!,
    )!;
    await expectLater(operation.result, interrupted);
    gate.complete(connections.configuration);
    await Future<void>.delayed(Duration.zero);
    expect(generation.calls, isEmpty);
  });

  test('oversized external input never reaches route preparation', () {
    expect(
      () => authorize(raw: List.filled(257, _rawMessage)),
      throwsA(_failure(ChatFailureKind.requestTooLarge)),
    );
    expect(generation.calls, isEmpty);
    expect(connections.loadAttempts, 0);
  });
}

Matcher _failure(ChatFailureKind kind) =>
    isA<ChatFailure>().having((error) => error.kind, 'kind', kind);

Matcher _failsWith(ChatFailureKind kind) => throwsA(_failure(kind));

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(condition(), isTrue);
}

final class _Source {
  final revoked = Completer<void>();
  bool get current => !revoked.isCompleted;

  void revoke() {
    if (!revoked.isCompleted) revoked.complete();
  }
}
