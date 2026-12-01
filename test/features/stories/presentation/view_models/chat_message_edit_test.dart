// 验证消息编辑状态、草稿保护、异步竞态和失败后的保存重试，不触发模型生成。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_message_edit.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/chat_message_edit_fixture.dart';
import '../../../../support/inline_regex_matcher.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

void main() {
  late MemoryChatSessionRepository storage;
  late MemoryModelConnectionRepository connections;
  late MemoryChatGenerationRepository generation;
  late MemoryResourceCatalogRepository resources;
  late ChatViewModel model;

  setUp(() async {
    storage = MemoryChatSessionRepository();
    final snapshot = messageEditSnapshot();
    storage.records[snapshot.id] = snapshot;
    connections = MemoryModelConnectionRepository();
    generation = MemoryChatGenerationRepository();
    resources = MemoryResourceCatalogRepository();
    model = ChatViewModel(
      connections: connections,
      generation: generation,
      sessions: storage,
      resources: resources,
      regexMatcher: InlineRegexMatcher(),
    );
    await model.ready;
    model.openSession(snapshot.id);
  });

  tearDown(() async {
    model.dispose();
    await model.flush();
    await generation.dispose();
  });

  for (final part in ChatMessagePart.values) {
    test('$part changes only its body and keeps draft and metadata', () async {
      final session = model.currentSession!;
      final before = model.turns.single;
      model.setDraft('typing the next message');
      final draftRevision = session.draftRevision;
      expect(model.opening, 'Hello Synthetic');
      final edit = model.captureMessageEdit(part, before.id)!;
      expect(
        await model.saveMessageEdit(edit, '  revised {{char}}\ntext  '),
        ChatMessageEditResult.saved,
      );
      final turn = model.turns.single;
      expect(turn.id, before.id);
      expect(turn.status, before.status);
      expect(turn.failure, before.failure);
      expect(turn.routing, same(before.routing));
      // 投影重建列表，但资源身份与修订必须逐项保持。
      expect(turn.resourcePins, equals(before.resourcePins));
      expect(model.draft, 'typing the next message');
      expect(session.draftRevision, draftRevision);
      expect(session.dirty, isFalse);
      final stored = storage.records[session.id]!;
      switch (part) {
        case ChatMessagePart.opening:
          expect(stored.opening, '  revised {{char}}\ntext  ');
          expect(model.opening, '  revised Synthetic\ntext  ');
          expect(turn, same(before));
          expect(session.character.openingMessage, 'Hello {{char}}');
        case ChatMessagePart.user:
          expect(stored.turns.single.userText, '  revised {{char}}\ntext  ');
          expect(turn.assistantText, before.assistantText);
          expect(session.title, turn.userText);
        case ChatMessagePart.assistant:
          expect(
            stored.turns.single.assistantText,
            '  revised {{char}}\ntext  ',
          );
          expect(turn.userText, before.userText);
          expect(session.preview, turn.assistantText);
      }
      expect(connections.loadAttempts, 0);
      expect(generation.calls, isEmpty);
      expect(resources.loads, 0);
    });
  }

  test(
    'invalid, missing and unchanged edits do not save or run regex',
    () async {
      expect(model.captureMessageEdit(ChatMessagePart.user, 'missing'), isNull);
      for (final part in ChatMessagePart.values) {
        final edit = model.captureMessageEdit(part, 'turn-edit')!;
        for (final text in [
          '',
          ' \n ',
          'bad\u0000text',
          'x' * (ChatMessageLimits.forPart(part) + 1),
        ]) {
          expect(
            await model.saveMessageEdit(edit, text),
            ChatMessageEditResult.invalid,
          );
        }
        expect(
          await model.saveMessageEdit(edit, edit.original),
          ChatMessageEditResult.unchanged,
        );
      }
      expect(storage.writes, isEmpty);
      expect(resources.loads, 0);
      expect(generation.calls, isEmpty);
    },
  );

  test(
    'editing restored user detaches retry link without overwriting draft',
    () async {
      final snapshot = messageEditSnapshot(
        id: 'failed-session',
        status: ChatTurnStatus.failed,
        restored: true,
      );
      storage.records[snapshot.id] = snapshot;
      model.dispose();
      await model.flush();
      model = ChatViewModel(
        connections: connections,
        generation: generation,
        sessions: storage,
      );
      await model.ready;
      model.openSession(snapshot.id);
      final session = model.currentSession!;
      final failure = session.failure;
      final replyEdit = model.captureMessageEdit(
        ChatMessagePart.assistant,
        'turn-edit',
      )!;
      expect(
        await model.saveMessageEdit(replyEdit, 'revised partial'),
        ChatMessageEditResult.saved,
      );
      expect(session.restoredTurnId, 'turn-edit');
      final userEdit = model.captureMessageEdit(
        ChatMessagePart.user,
        'turn-edit',
      )!;
      expect(
        await model.saveMessageEdit(userEdit, 'revised question'),
        ChatMessageEditResult.saved,
      );
      expect(session.restoredTurnId, isNull);
      expect(session.draft, 'original user');
      expect(session.draftRevision, 0);
      expect(session.failure, failure);
      expect(model.retryableTurn!.status, ChatTurnStatus.failed);
      expect(storage.records[snapshot.id]!.restoredTurnId, isNull);
      expect(generation.calls, isEmpty);
    },
  );

  test(
    'a changed message and leaving then returning invalidate old editors',
    () async {
      final first = model.captureMessageEdit(
        ChatMessagePart.user,
        'turn-edit',
      )!;
      final second = model.captureMessageEdit(
        ChatMessagePart.user,
        'turn-edit',
      )!;
      await model.saveMessageEdit(first, 'first save');
      expect(
        await model.saveMessageEdit(second, 'obsolete'),
        ChatMessageEditResult.stale,
      );
      final opening = model.captureMessageEdit(ChatMessagePart.opening)!;
      final id = model.sessionId!;
      model.newSession();
      model.openSession(id);
      expect(
        await model.saveMessageEdit(opening, 'obsolete'),
        ChatMessageEditResult.stale,
      );
      expect(model.opening, 'Hello Synthetic');
    },
  );

  test('starting and stopping generation invalidates an open editor', () async {
    final edit = model.captureMessageEdit(ChatMessagePart.opening)!;
    final barrier = Completer<void>();
    connections.configurationLoadBarrier = barrier.future.then(
      (_) => connections.configuration,
    );
    expect(model.send('new message'), isTrue);
    expect(model.canEditMessages, isFalse);
    expect(model.captureMessageEdit(ChatMessagePart.opening), isNull);
    model.stop();
    expect(
      await model.saveMessageEdit(edit, 'obsolete'),
      ChatMessageEditResult.stale,
    );
    barrier.complete();
    await Future<void>.delayed(Duration.zero);
    expect(generation.calls, isEmpty);
  });

  test(
    'regex wait locks sends and duplicate saves but not draft updates',
    () async {
      model.setResources(
        model.captureSettings()!,
        ChatResourceSelection(regexRuleIds: ['rule']),
      );
      await model.flush();
      final barrier = Completer<ResourceCatalogSnapshot>();
      resources.loadBarrier = barrier.future;
      final edit = model.captureMessageEdit(ChatMessagePart.user, 'turn-edit')!;
      final saving = model.saveMessageEdit(edit, 'revised');
      expect(model.canSend, isFalse);
      expect(model.send('accidental generation'), isFalse);
      expect(model.retryLast(), isFalse);
      expect(
        await model.saveMessageEdit(edit, 'duplicate'),
        ChatMessageEditResult.stale,
      );
      model.setDraft('typing while processing');
      barrier.complete(
        ResourceCatalogSnapshot(
          regexRules: [
            RegexRule(
              id: 'rule',
              name: 'Rule',
              pattern: 'unused',
              replacement: 'other',
            ),
          ],
        ),
      );
      expect(await saving, ChatMessageEditResult.saved);
      expect(model.draft, 'typing while processing');
      expect(model.canSend, isTrue);
      expect(storage.records[model.sessionId]!.draft, model.draft);
      expect(generation.calls, isEmpty);
    },
  );

  for (final dispose in [false, true]) {
    test(
      'regex completion after ${dispose ? 'dispose' : 'switch'} cannot edit',
      () async {
        model.setResources(
          model.captureSettings()!,
          ChatResourceSelection(regexRuleIds: ['rule']),
        );
        await model.flush();
        final session = model.currentSession!;
        final barrier = Completer<ResourceCatalogSnapshot>();
        resources.loadBarrier = barrier.future;
        final edit = model.captureMessageEdit(
          ChatMessagePart.assistant,
          'turn-edit',
        )!;
        final saving = model.saveMessageEdit(edit, 'obsolete');
        if (dispose) {
          model.dispose();
        } else {
          model.newSession();
        }
        barrier.complete(
          ResourceCatalogSnapshot(
            regexRules: [
              RegexRule(
                id: 'rule',
                name: 'Rule',
                pattern: 'unused',
                replacement: 'other',
              ),
            ],
          ),
        );
        expect(await saving, ChatMessageEditResult.stale);
        expect(session.turns.single.assistantText, 'original reply');
        if (dispose) {
          model = ChatViewModel(
            connections: connections,
            generation: generation,
            sessions: storage,
          );
          await model.ready;
        }
      },
    );
  }

  test(
    'save failure retains edited state for retry without generating',
    () async {
      storage.failSave = true;
      final edit = model.captureMessageEdit(
        ChatMessagePart.assistant,
        'turn-edit',
      )!;
      expect(
        await model.saveMessageEdit(edit, 'edited reply'),
        ChatMessageEditResult.saveFailed,
      );
      expect(model.turns.single.assistantText, 'edited reply');
      expect(model.currentSession!.saveFailed, isTrue);
      expect(model.currentSession!.dirty, isTrue);
      expect(
        storage.records[model.sessionId]!.turns.single.assistantText,
        'original reply',
      );
      storage.failSave = false;
      expect(await model.retrySave(), isTrue);
      expect(
        storage.records[model.sessionId]!.turns.single.assistantText,
        'edited reply',
      );
      expect(model.currentSession!.dirty, isFalse);
      expect(connections.loadAttempts, 0);
      expect(generation.calls, isEmpty);
    },
  );

  test(
    'regex failure and invalid rewritten bodies never mutate stored messages',
    () async {
      model.setResources(
        model.captureSettings()!,
        ChatResourceSelection(regexRuleIds: ['rule']),
      );
      await model.flush();
      final edit = model.captureMessageEdit(ChatMessagePart.user, 'turn-edit')!;
      final writes = storage.writes.length;
      for (final (pattern, replacement, result) in [
        ('/[/', 'bad', ChatMessageEditResult.regexFailed),
        ('revised', '', ChatMessageEditResult.invalid),
        ('revised', 'bad\u0000text', ChatMessageEditResult.invalid),
        (
          'revised',
          'x' * (ChatMessageLimits.user + 1),
          ChatMessageEditResult.invalid,
        ),
      ]) {
        resources.catalog = ResourceCatalogSnapshot(
          regexRules: [
            RegexRule(
              id: 'rule',
              name: 'Rule',
              pattern: pattern,
              replacement: replacement,
              runOnEdit: true,
              placements: const [RegexPlacement.userInput],
            ),
          ],
        );
        expect(await model.saveMessageEdit(edit, 'revised'), result);
        expect(model.turns.single.userText, 'original user');
        expect(model.canEditMessages, isTrue);
        expect(storage.writes.length, writes);
      }
      resources.failLoad = true;
      expect(
        await model.saveMessageEdit(edit, 'revised'),
        ChatMessageEditResult.regexFailed,
      );
      expect(model.draft, 'unfinished draft');
      expect(generation.calls, isEmpty);
    },
  );

  test(
    'stopped acceptance save still blocks editing until it settles',
    () async {
      connections.connection = const ModelConnection(
        baseUrl: 'https://example.invalid/v1',
        apiKey: 'synthetic',
        modelId: 'synthetic',
      );
      final entered = Completer<void>();
      final release = Completer<void>();
      storage.beforeSave = (snapshot) async {
        if (snapshot.turns.length > 1) {
          if (!entered.isCompleted) entered.complete();
          await release.future;
        }
      };
      expect(model.send('next'), isTrue);
      await entered.future;
      model.stop();
      expect(model.busy, isFalse);
      expect(model.captureMessageEdit(ChatMessagePart.opening), isNull);
      expect(model.canEditMessages, isFalse);
      release.complete();
      await model.flush();
      await Future<void>.delayed(Duration.zero);
      expect(model.canEditMessages, isTrue);
      expect(generation.calls, isEmpty);
    },
  );

  test('older pending draft write cannot overwrite the edit', () async {
    final barrier = Completer<void>();
    storage.saveBarrier = barrier.future;
    model.setDraft('draft one');
    final firstWrite = model.flush();
    final edit = model.captureMessageEdit(ChatMessagePart.user, 'turn-edit')!;
    final saving = model.saveMessageEdit(edit, 'edited question');
    model.setDraft('draft two');
    final lastWrite = model.flush();
    barrier.complete();
    await firstWrite;
    expect(await saving, ChatMessageEditResult.saved);
    await lastWrite;
    final stored = storage.records[model.sessionId]!;
    expect(stored.turns.single.userText, 'edited question');
    expect(stored.draft, 'draft two');
  });
}
