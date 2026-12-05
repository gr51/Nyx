// 验证卡片脚本按会话租约与真实候选归属写入，保存失败或撤销不得发布 UI 状态。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_script_lease.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/tavern_helper_plugin/presentation/services/chat_card_script_host.dart';
import 'package:nyx/features/stories/data/services/chat_card_generation_host.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_session_adapter.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('session port delegates current state and listeners without a second owner', () async {
    final f = await _fixture();
    final port = ChatCardSessionAdapter(f.model);
    expect(port.currentSession, same(f.model.currentSession));
    expect(port.sessions, f.model.sessions);
    var notifications = 0;
    void draftChanged() => notifications++;
    port.addDraftListener(draftChanged);
    addTearDown(() => port.removeDraftListener(draftChanged));
    port.setDraft('from-card-port');
    expect(f.model.draft, 'from-card-port');
    f.model.setDraft('from-session-owner');
    expect(port.draft, 'from-session-owner');
    expect(notifications, 2);
    port.removeDraftListener(draftChanged);
    f.model.setDraft('after-remove');
    expect(notifications, 2);
  });

  test('vars.get rejects a delayed owner read after its captured source index changes', () async {
    final f = await _fixture();
    final gate = Completer<void>();
    final entered = Completer<void>();
    final host = ChatCardScriptHost(
      chat: ChatCardSessionAdapter(f.model),
      isCurrent: () => true,
      isAuthorized: () => true,
      readScopedVariables: (_) async {
        entered.complete();
        await gate.future;
        return {'global': true};
      },
    );
    addTearDown(host.dispose);
    final pending = host.dispatchNativeTrusted(
      'vars.get',
      {'target': {'type': 'global'}},
      request: _context(),
    );
    final rejected = expectLater(pending, _state('unavailable'));
    await entered.future;
    final session = f.model.currentSession!;
    final stream = session.messageStream;
    final changed = stream.messages[3].selectSwipe(1)!;
    session.replaceMessageStream(stream.copyWith(messages: [
      for (final (index, item) in stream.messages.indexed)
        index == 3 ? changed : item,
    ]));
    gate.complete();
    await rejected;
    expect(f.repository.guardedWrites, 0);
  });

  test('vars.replace honors expected revision, operation replay and source lease', () async {
    final f = await _fixture();
    final request = _context(messageIndex: 3);
    final params = {
      'target': {'type': 'chat'},
      'variables': {'native': 7},
      'opId': 'native-vars-op',
      'expectedRevision': 1,
    };
    expect(await f.host.dispatchNativeTrusted('vars.replace', params, request: request),
        {'revision': 2});
    expect(await f.host.dispatchNativeTrusted('vars.replace', params, request: request),
        {'revision': 2});
    await expectLater(
      f.host.dispatchNativeTrusted('vars.replace', {
        ...params,
        'variables': {'different': true},
      }, request: request),
      _state('conflict'),
    );
    await expectLater(
      f.host.dispatchNativeTrusted('vars.replace', {
        ...params,
        'opId': 'stale-native-vars-op',
      }, request: request),
      _state('stale'),
    );
    expect(f.repository.guardedWrites, 1);
    expect(f.model.currentSession!.messageStream.chatVariables, {'native': 7});
  });

  test('vars.replace write callback cannot commit after captured source shifts', () async {
    final f = await _fixture();
    final gate = Completer<void>();
    final entered = Completer<void>();
    final host = ChatCardScriptHost(
      chat: ChatCardSessionAdapter(f.model),
      isCurrent: () => true,
      isAuthorized: () => true,
      writeScopedVariables: (_, _, {required opId, required expectedRevision,
        required isCurrent, required revoked}) async {
        entered.complete();
        await gate.future;
        if (!isCurrent()) return null;
        return expectedRevision + 1;
      },
    );
    addTearDown(host.dispose);
    final pending = host.dispatchNativeTrusted('vars.replace', {
      'target': {'type': 'global'},
      'variables': {'late': true},
      'opId': 'late-write',
      'expectedRevision': 1,
    }, request: _context(messageIndex: 3));
    final rejected = expectLater(pending, _state('unavailable'));
    await entered.future;
    final session = f.model.currentSession!;
    final stream = session.messageStream;
    final changed = stream.messages[3].selectSwipe(1)!;
    session.replaceMessageStream(stream.copyWith(messages: [
      for (final (index, item) in stream.messages.indexed)
        index == 3 ? changed : item,
    ]));
    gate.complete();
    await rejected;
    expect(f.repository.guardedWrites, 0);
  });

  test('开场白 MVU 写入并 flush 后按新修订替换正文且保留其他消息', () async {
    final f = await _fixture();
    final request = _context(messageIndex: 0);
    final before = f.model.currentSession!.messageStream;
    final variables = {
      'stat_data': {'姓名': '林霜', '难度': '标准'},
    };
    expect(
      await f.host.dispatchTrusted('vars.set', {
        'opId': 'opening-vars',
        'expectedRevision': 1,
        'target': {'type': 'message', 'message_id': 0, 'swipe_id': 0},
        'variables': variables,
      }, request: request),
      {'revision': 2},
    );
    expect(
      await f.host.dispatchTrusted('state.flush', {
        'revision': 2,
      }, request: request),
      {'revision': 2},
    );
    final patch = {
      'opId': 'opening-text',
      'expectedRevision': 2,
      'messages': [
        {'message_id': 0, 'message': '旅途从这里开始。'},
      ],
      'options': {'refresh': 'all'},
    };
    expect(await f.host.dispatchTrusted('chat.set', patch, request: request), {
      'revision': 3,
    });
    // 重复回执不能再次保存或因旧 expectedRevision 被误判 stale。
    expect(await f.host.dispatchTrusted('chat.set', patch, request: request), {
      'revision': 3,
    });
    final stored = f.repository.memory.records['session-card']!;
    expect(stored.opening, '旅途从这里开始。');
    expect(stored.messageStream.opening!.id, 'msg-opening');
    expect(stored.messageStream.opening!.selectedVariables, variables);
    expect(
      stored.messageStream.messages.skip(1).map((record) => record.swipes),
      before.messages.skip(1).map((record) => record.swipes),
    );
    expect(f.repository.guardedWrites, 2);
  });

  test(
    'trusted context does not enable structural or generation owners',
    () async {
      final f = await _fixture();
      for (final method in [
        'chat.create',
        'chat.delete',
        'chat.rotate',
        'generate.start',
        'generate.raw',
        'generate.cancel',
        'slash.trigger',
      ]) {
        await expectLater(
          f.host.dispatchTrusted(method, {}, request: _context()),
          _state('unavailable'),
        );
      }
      expect(f.repository.guardedWrites, 0);
      expect(f.generation.calls, isEmpty);
    },
  );

  test(
    'structural owner persists and receipts cannot cross documents',
    () async {
      final f = await _fixture();
      final host = _structuralHost(f);
      final params = _create(1);
      expect(
        await host.dispatchTrusted('chat.create', params, request: _context()),
        {'revision': 2},
      );
      final saved = f.repository.memory.records['session-card']!;
      expect(saved.messageStream.messages.last.mes, 'fake added');
      expect(saved.messageStream.messages.last.selectedVariables, {'fake': 1});
      expect(saved.messageStream.messages.last.selectedInfo, {'note': true});
      expect(saved.messageStream.turnLinks.length, 1);
      expect(
        await host.dispatchTrusted('chat.create', params, request: _context()),
        {'revision': 2},
      );
      await expectLater(
        host.dispatchTrusted('chat.create', {
          ...params,
          'options': {'insert_before': 0},
        }, request: _context()),
        _state('conflict'),
      );
      await expectLater(
        host.dispatchTrusted(
          'chat.create',
          params,
          request: _context(document: 'another'),
        ),
        _state('stale'),
      );
      await expectLater(
        host.dispatch(
          'chat.create',
          params,
          messageIndex: 3,
          documentId: 'one',
          requestCurrent: () => true,
        ),
        _state('unavailable'),
      );
      expect(f.repository.guardedWrites, 1);
    },
  );

  test(
    'structural owner deletes unlinked records and rotates safely',
    () async {
      final f = await _fixture();
      final host = _structuralHost(f);
      expect(
        await host.dispatchTrusted('chat.rotate', {
          'opId': 'rotate',
          'expectedRevision': 1,
          'begin': 1,
          'middle': 2,
          'end': 4,
        }, request: _context()),
        {'revision': 2},
      );
      expect(
        f.model.currentSession!.messageStream.messages.last.id,
        'msg-system',
      );
      expect(
        await host.dispatchTrusted('chat.delete', {
          'opId': 'delete',
          'expectedRevision': 2,
          'message_ids': [3],
        }, request: _context(messageIndex: 2)),
        {'revision': 3},
      );
      expect(
        f
            .repository
            .memory
            .records['session-card']!
            .messageStream
            .messages
            .length,
        3,
      );
      expect(f.model.currentSession!.messageStream.turnLinks.length, 1);
      await expectLater(
        host.dispatchTrusted('chat.delete', {
          'opId': 'partial-pair',
          'expectedRevision': 3,
          'message_ids': [1],
        }, request: _context(messageIndex: 2)),
        _state('unavailable'),
      );
      expect(f.repository.guardedWrites, 2);
    },
  );

  test(
    'structural failure has no success receipt and exact retry commits',
    () async {
      final f = await _fixture();
      final host = _structuralHost(f);
      f.repository.fail = true;
      await expectLater(
        host.dispatchTrusted('chat.create', _create(1), request: _context()),
        throwsStateError,
      );
      expect(f.model.currentSession!.revision, 1);
      f.repository.fail = false;
      expect(
        await host.dispatchTrusted(
          'chat.create',
          _create(1),
          request: _context(),
        ),
        {'revision': 2},
      );
      expect(f.repository.guardedWrites, 2);
    },
  );

  for (final stop in ['revoke', 'dispose', 'deadline']) {
    test('trusted $stop stops a pending structural write at CAS', () async {
      final f = await _fixture();
      final host = _structuralHost(f);
      final gate = Completer<void>();
      final revoked = Completer<void>();
      f.repository.gate = gate.future;
      final pending = host.dispatchTrusted(
        'chat.create',
        _create(1),
        request: _context(
          revoked: revoked.future,
          deadline: stop == 'deadline'
              ? DateTime.now().add(const Duration(milliseconds: 30))
              : null,
        ),
      );
      final rejected = expectLater(pending, throwsStateError);
      await f.repository.entered.future;
      switch (stop) {
        case 'revoke':
          revoked.complete();
        case 'dispose':
          host.dispose();
        case 'deadline':
          await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await Future<void>.value();
      gate.complete();
      await rejected;
      expect(f.repository.memory.records['session-card']!.revision, 1);
      expect(f.model.currentSession!.messageStream.messages.length, 4);
    });
  }

  test(
    'already revoked and expired contexts never reach guarded save',
    () async {
      final f = await _fixture();
      final host = _structuralHost(f);
      for (final request in [
        _context(revoked: Future<void>.value()),
        _context(deadline: DateTime.now().subtract(const Duration(seconds: 1))),
      ]) {
        await expectLater(
          host.dispatchTrusted('chat.create', _create(1), request: request),
          throwsStateError,
        );
      }
      expect(f.repository.guardedWrites, 0);
    },
  );

  test('generation coordinator requires a real native lease', () async {
    final f = await _fixture();
    var confirmations = 0;
    final coordinator = ChatCardGenerationHost(
      chat: f.model,
      isAuthorized: () => true,
      confirm: (proposal, {required isCurrent, required revoked}) {
        confirmations++;
        return false;
      },
    );
    final host = ChatCardScriptHost(
      chat: ChatCardSessionAdapter(f.model),
      isCurrent: () => true,
      isAuthorized: () => true,
      generationCoordinator: coordinator,
    );
    addTearDown(host.dispose);
    await expectLater(
      host.dispatchTrusted('generate.start', {
        'config': {'user_input': 'fake input'},
      }, request: _context()),
      _state('unavailable'),
    );
    expect(confirmations, 0);
    expect(f.generation.calls, isEmpty);
  });

  for (final stop in ['revoke', 'dispose']) {
    test(
      'native generation $stop cancels pending exact-request approval',
      () async {
        final f = await _fixture();
        final entered = Completer<ChatCardGenerationRequest>();
        final cancelled = Completer<void>();
        final release = Completer<void>();
        final coordinator = ChatCardGenerationHost(
          chat: f.model,
          isAuthorized: () => true,
          confirm: (proposal, {required isCurrent, required revoked}) async {
            entered.complete(proposal);
            await revoked;
            cancelled.complete();
            await release.future;
            expect(isCurrent(), isFalse);
            return true;
          },
        );
        final host = ChatCardScriptHost(
          chat: ChatCardSessionAdapter(f.model),
          isCurrent: () => true,
          isAuthorized: () => true,
          generationCoordinator: coordinator,
        );
        addTearDown(host.dispose);
        final registry = CompatibilityScriptLeaseRegistry()..beginGeneration(1);
        final finished = Completer<void>();
        final pending = registry.run(
          _identity(),
          isCurrent: () => true,
          dispatch: (lease) async {
            try {
              return await host.dispatchTrusted(
                'generate.start',
                {
                  'config': {
                    'user_input': 'fake input',
                    'generation_id': 'fake-job',
                  },
                },
                request: ChatCardScriptRequestContext.fromLease(
                  messageIndex: 3,
                  lease: lease,
                ),
              );
            } finally {
              finished.complete();
            }
          },
        );
        final rejected = expectLater(
          pending,
          throwsA(isA<CompatibilityScriptLeaseRejection>()),
        );
        final proposal = await entered.future;
        expect(proposal.presetInput, 'fake input');
        if (stop == 'dispose') {
          host.dispose();
        } else {
          registry.revokeAll(CompatibilityScriptRevocation.cancelled);
        }
        await cancelled.future;
        expect(finished.isCompleted, isFalse);
        release.complete();
        await rejected;
        await finished.future;
        expect(f.generation.calls, isEmpty);
      },
    );
  }

  test('bounded receipts never evict a live operation identity', () async {
    final f = await _fixture();
    final first = _vars(1, {'first': true});
    await f.dispatch('vars.set', first);
    for (var i = 1; i < 256; i++) {
      await f.dispatch('vars.set', {
        ..._vars(i + 1, {'i': i}),
        'opId': 'operation-$i',
      });
    }
    await expectLater(
      f.dispatch('vars.set', {
        ..._vars(257, {'overflow': true}),
        'opId': 'overflow',
      }),
      throwsStateError,
    );
    expect(await f.dispatch('vars.set', first), {'revision': 2});
    expect(f.repository.guardedWrites, 256);
    expect(f.model.currentSession!.revision, 257);
  });

  test(
    'write capability cannot be assumed from a read-write repository',
    () async {
      final sessions = _ReadWriteOnlySessions();
      sessions.memory.records['session-card'] = storageSnapshot(
        id: 'session-card',
      );
      final generation = MemoryChatGenerationRepository();
      final model = ChatViewModel(
        connections: MemoryModelConnectionRepository(),
        generation: generation,
        sessions: sessions,
      );
      await model.ready;
      model.openSession('session-card');
      final host = ChatCardScriptHost(
        chat: ChatCardSessionAdapter(model),
        isCurrent: () => true,
        isAuthorized: () => true,
      );
      await expectLater(
        host.dispatch(
          'vars.set',
          {
            'opId': '1',
            'expectedRevision': 1,
            'target': {'type': 'chat'},
            'variables': {'denied': true},
          },
          messageIndex: 2,
          documentId: 'plain',
          requestCurrent: () => true,
        ),
        throwsStateError,
      );
      expect(sessions.memory.records['session-card']!.revision, 1);
      model.dispose();
      await generation.dispose();
    },
  );

  test(
    'codec nested maps normalize safely and null message is rejected',
    () async {
      final f = await _fixture();
      expect(
        await f.dispatch('vars.set', {
          'opId': 'codec',
          'expectedRevision': 1,
          'target': <Object?, Object?>{'type': 'chat'},
          'variables': <Object?, Object?>{
            'codec': <Object?, Object?>{'x': 1},
          },
        }),
        {'revision': 2},
      );
      expect(f.model.currentSession!.messageStream.chatVariables, {
        'codec': {'x': 1},
      });
      await expectLater(
        f.dispatch('chat.set', {
          'opId': 'null',
          'expectedRevision': 2,
          'messages': [
            {'message_id': 3, 'message': null},
          ],
        }),
        throwsStateError,
      );
    },
  );

  test(
    'snapshot uses canonical indices and exposes only allowed session context without credentials or grants',
    () async {
      const connection = ModelConnection(
        baseUrl: 'https://snapshot-host-canary.invalid/v1',
        apiKey: 'snapshot-api-key-canary',
        modelId: 'snapshot-model-canary',
        headers: {'X-Private-Canary': 'snapshot-header-canary'},
        extraBody: {'private_option': 'snapshot-body-canary'},
      );
      final f = await _fixture(connection: connection);
      final snapshot = f.host.snapshot();
      expect(snapshot['revision'], 1);
      final messages = snapshot['messages']! as List;
      expect(messages, hasLength(4));
      expect((messages[1] as Map)['role'], 'system');
      expect((messages[3] as Map)['swipes'], ['reply-a', 'reply-b']);
      expect((messages[3] as Map)['swipes_data'], [
        {'a': 1},
        {'b': 2},
      ]);
      expect(snapshot['variables'], {
        'chat': {'base': 1},
        'character': {},
      });
      expect(snapshot['context'], {
        'chatId': 'session-card',
        'composer': {'text': '未发送草稿', 'draftRevision': 0},
        'characterId': 'synthetic-character',
        'userName': 'User',
        'characterName': '合成角色',
        'characterData': {
          'version': '',
          'creator': '',
          'creator_notes': '',
          'description': '仅用于存储测试的描述。',
          'first_messages': ['你好，我是 {{char}}。'],
          'name': '合成角色',
          'avatar': 'synthetic-character.png',
          'chat': 'session-card',
        },
        'saving': false,
        'chatMessageIndices': [0, 1, 2, 3],
        'generation': {
          'busy': false,
          'completedSerial': 0,
          'completedMessageIndex': null,
          'generatingMessageIndex': null,
        },
        'worldbooks': {
          'status': 'unavailable',
          'names': null,
          'character': null,
          'chat': {'status': 'unavailable', 'name': null},
        },
        'worldbookSettings': {
          'selected_global_lorebooks': <String>[],
          'context_percentage': 100,
          'budget_cap': 0,
          'max_recursion_steps': 0,
          'insertion_strategy': 'character_first',
          'use_group_scoring': false,
          'overflow_alert': false,
          'scan_depth': 2,
          'include_names': true,
          'min_activations': 0,
          'max_depth': 0,
          'recursive': true,
          'case_sensitive': false,
          'match_whole_words': false,
          'nyx_scope': 'session',
          'nyx_character_budget': 32768,
        },
        'script_buttons': <String, Object?>{},
      });
      final encoded = jsonEncode(snapshot);
      for (final forbidden in [
        'apiKey',
        'baseUrl',
        'modelId',
        'headers',
        'extraBody',
        'pluginGrants',
        connection.baseUrl,
        connection.apiKey,
        connection.modelId,
        ...connection.headers.keys,
        ...connection.headers.values,
        ...connection.extraBody.keys,
        ...connection.extraBody.values.cast<String>(),
      ]) {
        expect(encoded, isNot(contains(forbidden)), reason: forbidden);
      }
      expect(f.model.currentSession!.pluginGrants, isEmpty);
    },
  );

  test(
    'own selected message variables persist without losing turn metadata',
    () async {
      final f = await _fixture();
      final result = await f.dispatch('vars.set', _vars(1, {'own': true}));
      expect(result, {'revision': 2});
      final stream = f.model.currentSession!.messageStream;
      expect(stream.messages[3].variables, [
        {'own': true},
        {'b': 2},
      ]);
      expect(stream.messages[2].selectedVariables, isEmpty);
      expect(stream.chatMetadata['unrelated'], {'keep': true});
      expect(stream.messages[3].extra, {'imported': true});
      expect(stream.messages[3].swipeInfo, [
        {'aInfo': true},
        {'bInfo': true},
      ]);
      expect(stream.turnLinks, hasLength(1));
      expect(stream.projectTurns().single.replies.first.variableReleaseRanges, [
        (start: 0, end: 7),
      ]);
      expect(
        f
            .repository
            .memory
            .records['session-card']!
            .messageStream
            .messages[3]
            .selectedVariables,
        {'own': true},
      );
      expect(f.model.currentSession!.pluginGrants, isEmpty);
    },
  );

  test(
    'same op replays, conflicting reuse rejects, documents isolate op IDs',
    () async {
      final f = await _fixture();
      final params = _vars(1, {'own': true});
      expect(await f.dispatch('vars.set', params), {'revision': 2});
      expect(await f.dispatch('vars.set', params), {'revision': 2});
      expect(f.repository.guardedWrites, 1);
      await expectLater(
        f.dispatch('vars.set', _vars(1, {'own': false})),
        throwsStateError,
      );
      await expectLater(
        f.dispatch('vars.set', {...params, 'opId': 'new'}),
        throwsStateError,
      );
      expect(
        await f.dispatch(
          'vars.set',
          _vars(2, {'second': true}),
          document: 'two',
        ),
        {'revision': 3},
      );
    },
  );

  test('message updates use immutable projection and strip only edited authorization', () async {
    final f = await _fixture();
    await f.dispatch('chat.set', {
      'opId': 'edit',
      'expectedRevision': 1,
      'messages': [
        {'message_id': 2, 'message': 'updated user'},
        {'message_id': 3, 'message': 'changed reply', 'is_hidden': true},
      ],
      'options': {'refresh': 'none'},
    });
    final stream = f.model.currentSession!.messageStream;
    expect(stream.messages[2].mes, 'updated user');
    expect(stream.messages[3].mes, 'changed reply');
    expect(stream.messages[3].hidden, isTrue);
    expect(stream.messages[3].variables, [
      {'a': 1},
      {'b': 2},
    ]);
    expect(stream.projectTurns().single.replies.first.variableReleaseRanges, [
      (start: 0, end: 13),
    ]);
    expect(stream.projectTurns().single.replies[1].variableReleaseRanges, [
      (start: 0, end: 7),
    ]);
    expect(stream.messages[1].mes, 'unprojected');
  });

  test(
    'unsupported scopes, foreign data, invalid bounds and grants fail closed',
    () async {
      final f = await _fixture();
      for (final type in [
        'global',
        'character',
        'preset',
        'script',
        'extension',
      ]) {
        await expectLater(
          f.dispatch('vars.set', {
            'opId': type,
            'expectedRevision': 1,
            'target': {'type': type},
            'variables': {'x': 1},
          }),
          throwsStateError,
        );
      }
      for (final target in [
        {'type': 'message', 'message_id': 2, 'swipe_id': 0},
        {'type': 'message', 'message_id': 3, 'swipe_id': 1},
      ]) {
        await expectLater(
          f.dispatch('vars.set', {..._vars(1, {}), 'target': target}),
          throwsStateError,
        );
      }
      await expectLater(
        f.dispatch('chat.set', {
          'opId': 'foreign',
          'expectedRevision': 1,
          'messages': [
            {
              'message_id': 2,
              'data': {'forged': true},
            },
          ],
        }),
        throwsStateError,
      );
      await expectLater(
        f.dispatch('vars.set', _vars(1, {'constructor': {}})),
        throwsStateError,
      );
      await expectLater(
        f.dispatch('vars.set', _vars(1, {'oversized': 'x' * 65537})),
        throwsStateError,
      );
      await expectLater(
        f.dispatch('plugin.grant', {
          'capabilities': ['*'],
        }),
        throwsStateError,
      );
      expect(f.repository.guardedWrites, 0);
      expect(f.model.currentSession!.revision, 1);
      expect(f.model.currentSession!.pluginGrants, isEmpty);
    },
  );

  test(
    'saving is durable-first; failures never expose tentative data',
    () async {
      final f = await _fixture();
      final gate = Completer<void>();
      f.repository.gate = gate.future;
      f.repository.fail = true;
      final pending = f.dispatch('vars.set', _vars(1, {'tentative': true}));
      final rejected = expectLater(pending, throwsStateError);
      await f.repository.entered.future;
      expect(f.model.currentSession!.revision, 1);
      expect(
        f.model.currentSession!.messageStream.messages[3].selectedVariables,
        {'a': 1},
      );
      gate.complete();
      await rejected;
      expect(f.model.currentSession!.revision, 1);
      expect(
        f.model.currentSession!.messageStream.messages[3].selectedVariables,
        {'a': 1},
      );
      expect(f.repository.memory.records['session-card']!.revision, 1);
    },
  );

  for (final reason in ['revoke', 'renderer', 'switch', 'backup', 'retire']) {
    test(
      '$reason during save rejects before publication and cannot leak state',
      () async {
        final f = await _fixture();
        final gate = Completer<void>();
        f.repository.gate = gate.future;
        final original = f.model.currentSession!;
        final pending = f.dispatch('vars.set', _vars(1, {'late': true}));
        final rejected = expectLater(pending, throwsStateError);
        await f.repository.entered.future;
        switch (reason) {
          case 'revoke':
            f.authorized = false;
          case 'renderer':
            f.rendererCurrent = false;
          case 'switch':
            f.model.openSession('session-other');
          case 'backup':
            f.model.pauseForBackup();
          case 'retire':
            f.model.retireAfterRestore();
        }
        gate.complete();
        await rejected;
        expect(original.revision, 1);
        expect(original.messageStream.messages[3].selectedVariables, {'a': 1});
        expect(f.repository.memory.records['session-card']!.revision, 1);
        expect(f.repository.memory.records['session-other']!.revision, 1);
      },
    );
  }

  test(
    'generation and slash stay closed even with a supplied callback',
    () async {
      final f = await _fixture();
      await expectLater(
        f.dispatch('generate.start', {'config': {}}),
        throwsStateError,
      );
      final calls = <String>[];
      final host = ChatCardScriptHost(
        chat: ChatCardSessionAdapter(f.model),
        isCurrent: () => true,
        isAuthorized: () => true,
        onGenerationRequest: (method, params) async {
          calls.add(method);
          return 'confirmed';
        },
      );
      for (final method in [
        'generate.start',
        'generate.raw',
        'generate.cancel',
        'slash.trigger',
      ]) {
        await expectLater(
          host.dispatch(
            method,
            {'command': '/send hi'},
            messageIndex: 3,
            documentId: 'confirmed',
          ),
          _state('unavailable'),
        );
      }
      expect(calls, isEmpty);
      expect(f.generation.calls, isEmpty);
    },
  );

  test(
    'structural methods reject rather than discard stream changes',
    () async {
      final f = await _fixture();
      final before = ChatSessionMapper.encode(
        f.model.currentSession!.snapshot(),
      );
      final operations = <(String, Map<String, Object?>)>[
        (
          'chat.create',
          {
            'messages': [
              {'role': 'user', 'message': 'new message'},
            ],
            'options': {'insert_before': 1},
          },
        ),
        (
          'chat.delete',
          {
            'message_ids': [1],
          },
        ),
        (
          'chat.delete',
          {
            'message_ids': [2],
          },
        ),
        (
          'chat.delete',
          {
            'message_ids': [2, 3],
          },
        ),
        (
          'chat.delete',
          {
            'message_ids': [0],
          },
        ),
        ('chat.rotate', {'begin': 0, 'middle': 1, 'end': 2}),
        ('chat.rotate', {'begin': 2, 'middle': 3, 'end': 4}),
        ('chat.rotate', {'begin': 0, 'middle': 0, 'end': 4}),
      ];
      for (final (method, params) in operations) {
        await expectLater(
          f.dispatch(method, {
            ...params,
            'opId': 'structural',
            'expectedRevision': 1,
          }),
          _state('unavailable'),
        );
      }
      expect(
        ChatSessionMapper.encode(f.model.currentSession!.snapshot()),
        before,
      );
      expect(f.repository.memory.records['session-card']!.revision, 1);
      expect(f.repository.guardedWrites, 0);
    },
  );

  test(
    'swipes round-trip through the saved document with links and data',
    () async {
      final f = await _fixture();
      final original = f.model.currentSession!.messageStream;
      final params = _set(1, [
        {
          'message_id': 3,
          'swipes': ['edited-a', 'reply-b'],
          'swipes_data': [
            {'own': true},
            {'b': 2},
          ],
          'swipes_info': [
            {'ownInfo': true},
            {'bInfo': true},
          ],
          'data': {'own': true},
          'extra': {'ownInfo': true},
        },
      ]);
      expect(await f.dispatch('chat.set', params), {'revision': 2});
      expect(await f.dispatch('chat.set', params), {'revision': 2});
      expect(f.repository.guardedWrites, 1);
      final saved = f.repository.memory.records['session-card']!;
      final restored = ChatSessionMapper.decode(
        ChatSessionMapper.encodeBytes(saved),
        fileId: saved.id,
      );
      expect(restored.revision, 2);
      final stream = restored.messageStream;
      final record = stream.messages[3];
      expect(record.swipes, ['edited-a', 'reply-b']);
      expect(record.variables, [
        {'own': true},
        {'b': 2},
      ]);
      expect(record.swipeInfo, [
        {'ownInfo': true},
        {'bInfo': true},
      ]);
      expect(record.id, original.messages[3].id);
      expect(record.createdAt, original.messages[3].createdAt);
      expect(record.name, original.messages[3].name);
      expect(record.extra, original.messages[3].extra);
      expect(stream.chatMetadata, original.chatMetadata);
      expect(stream.characterVariables, original.characterVariables);
      expect(
        stream.turnLinks.single.userMessageId,
        original.turnLinks.single.userMessageId,
      );
      expect(
        stream.turnLinks.single.assistantMessageId,
        original.turnLinks.single.assistantMessageId,
      );
      expect(
        stream.projectTurns().single.id,
        original.projectTurns().single.id,
      );
      expect(stream.projectTurns().single.replies.first.variableReleaseRanges, [
        (start: 0, end: 8),
      ]);
      expect(
        stream.projectTurns().single.replies[1],
        original.projectTurns().single.replies[1],
      );
      expect(f.model.currentSession!.pluginGrants, isEmpty);
    },
  );

  test(
    'swipe selection follows candidate variables and replay is lease gated',
    () async {
      final f = await _fixture();
      final params = _set(1, [
        {
          'message_id': 3,
          'swipes': ['reply-a', 'reply-b'],
          'swipe_id': 1,
        },
      ]);
      expect(await f.dispatch('chat.set', params), {'revision': 2});
      final stream = f.model.currentSession!.messageStream;
      expect(stream.messages[3].mes, 'reply-b');
      expect(stream.messages[3].selectedVariables, {'b': 2});
      expect(stream.projectTurns().single.selectedReply, 1);
      expect(stream.projectTurns().single.replies.first.variableReleaseRanges, [
        (start: 0, end: 7),
      ]);
      expect(await f.dispatch('chat.set', params), {'revision': 2});
      await expectLater(
        f.host.dispatch('chat.set', params, messageIndex: 3, documentId: 'one'),
        _state('unavailable'),
      );
      await expectLater(
        f.dispatch(
          'chat.set',
          _set(1, [
            {'message_id': 3, 'swipe_id': 0},
          ]),
        ),
        _state('conflict'),
      );
      f.rendererCurrent = false;
      await expectLater(f.dispatch('chat.set', params), _state('unavailable'));
      expect(f.repository.guardedWrites, 1);
    },
  );

  test(
    'editing an unselected swipe preserves the selected candidate and metadata',
    () async {
      final f = await _fixture();
      final original = f.model.currentSession!.messageStream;
      expect(
        await f.dispatch(
          'chat.set',
          _set(1, [
            {
              'message_id': 3,
              'swipes': ['reply-a', 'edited-b'],
            },
          ]),
        ),
        {'revision': 2},
      );
      final saved = f.repository.memory.records['session-card']!;
      final record = saved.messageStream.messages[3];
      expect(record.swipeId, 0);
      expect(record.mes, 'reply-a');
      expect(record.variables, original.messages[3].variables);
      expect(record.swipeInfo, original.messages[3].swipeInfo);
      expect(
        saved.turns.single.replies.first,
        original.projectTurns().single.replies.first,
      );
      expect(saved.turns.single.replies[1].text, 'edited-b');
      expect(saved.turns.single.replies[1].variableReleaseRanges, [
        (start: 0, end: 8),
      ]);
    },
  );

  test('aligned metadata echoes are allowed but foreign changes reject the entire batch', () async {
    final f = await _fixture();
    final rejected = <Map<String, Object?>>[
      {
        'message_id': 3,
        'swipes_data': [
          {'a': 1},
          {'b': 99},
        ],
      },
      {
        'message_id': 3,
        'swipes_info': [
          {'aInfo': true},
          {'foreign': true},
        ],
      },
      {
        'message_id': 3,
        'swipe_id': 1,
        'swipes_data': [
          {'a': 1},
          {'forged': true},
        ],
      },
      {
        'message_id': 2,
        'swipes_data': [
          {'forged': true},
        ],
      },
    ];
    for (final patch in rejected) {
      await expectLater(
        f.dispatch(
          'chat.set',
          _set(1, [
            {'message_id': 1, 'message': 'must not publish partial batch'},
            patch,
          ]),
        ),
        _state('unavailable'),
      );
    }
    expect(
      f.model.currentSession!.messageStream.messages[1].mes,
      'unprojected',
    );
    expect(f.repository.guardedWrites, 0);
    await f.dispatch(
      'chat.set',
      _set(1, [
        {
          'message_id': 2,
          'swipes': ['changed user'],
          'swipes_data': [<String, Object?>{}],
          'swipes_info': [<String, Object?>{}],
        },
      ]),
    );
    expect(
      f.model.currentSession!.messageStream.messages[2].mes,
      'changed user',
    );
  });

  test(
    'swipe resizing, malformed arrays and conflicting values never save',
    () async {
      final f = await _fixture();
      final unsupported = <Map<String, Object?>>[
        {'message': ''},
        {
          'swipes': ['only'],
        },
        {
          'swipes': ['only'],
          'swipes_data': [
            {'a': 1},
          ],
          'swipes_info': [
            {'aInfo': true},
          ],
        },
        {
          'swipes': ['reply-a', 'reply-b', 'third'],
        },
        {'role': 'system'},
        {'send_date': '2026-11-28T00:00:00.000Z'},
      ];
      final invalid = <Map<String, Object?>>[
        {'swipes': <String>[]},
        {
          'swipes': ['reply-a', 1],
        },
        {
          'swipes': ['reply-a', 'reply-b'],
          'message': 'conflicting text',
        },
        {'swipe_id': 2},
        {'swipe_id': -1},
        {
          'swipes_data': [<String, Object?>{}],
        },
        {
          'swipes_info': [<String, Object?>{}, null],
        },
        {'swipes_info': null},
        {
          'swipes_data': [
            {'a': 1},
            {'b': 2},
          ],
          'data': {'conflict': true},
        },
      ];
      for (final (code, patches) in [
        ('unavailable', unsupported),
        ('invalid', invalid),
      ]) {
        for (final patch in patches) {
          await expectLater(
            f.dispatch(
              'chat.set',
              _set(1, [
                {'message_id': 3, ...patch},
              ]),
            ),
            _state(code),
          );
        }
      }
      expect(f.repository.guardedWrites, 0);
      expect(f.model.currentSession!.revision, 1);
    },
  );

  test(
    'normalized legacy selected-only state stays on its original candidate',
    () async {
      final f = await _fixture(selectedOnly: true);
      final before = f.model.currentSession!.messageStream
          .projectTurns()
          .single;
      expect(before.replies.map((reply) => reply.status), [
        ChatTurnStatus.stopped,
        ChatTurnStatus.complete,
      ]);
      expect(
        await f.dispatch(
          'chat.set',
          _set(1, [
            {'message_id': 3, 'swipe_id': 1},
          ]),
        ),
        {'revision': 2},
      );
      final saved = f.repository.memory.records['session-card']!;
      final restored = ChatSessionMapper.decode(
        ChatSessionMapper.encodeBytes(saved),
        fileId: saved.id,
      );
      expect(restored.turns.single.selectedReply, 1);
      expect(restored.turns.single.replies, before.replies);
      expect(f.repository.guardedWrites, 1);
    },
  );

  test('restored user text must retain its draft correspondence', () async {
    final f = await _fixture(
      prepare: (snapshot) =>
          snapshot.copyWith(draft: 'question', restoredTurnId: 'turn-card'),
    );
    await expectLater(
      f.dispatch(
        'chat.set',
        _set(1, [
          {'message_id': 2, 'message': 'different restored question'},
        ]),
      ),
      _state('unavailable'),
    );
    expect(f.repository.guardedWrites, 0);
    expect(
      await f.dispatch(
        'chat.set',
        _set(1, [
          {'message_id': 2, 'message': ' question ', 'is_hidden': true},
        ]),
      ),
      {'revision': 2},
    );
    final saved = f.repository.memory.records['session-card']!;
    final restored = ChatSessionMapper.decode(
      ChatSessionMapper.encodeBytes(saved),
      fileId: saved.id,
    );
    expect(restored.draft, 'question');
    expect(restored.restoredTurnId, 'turn-card');
    expect(restored.turns.single.userText, ' question ');
  });

  test(
    'linked user text cannot become blank even when reply states exist',
    () async {
      final f = await _fixture();
      await expectLater(
        f.dispatch(
          'chat.set',
          _set(1, [
            {'message_id': 2, 'message': '  '},
          ]),
        ),
        _state('unavailable'),
      );
      expect(f.repository.guardedWrites, 0);
    },
  );

  for (final target in [0, 2, 3]) {
    test(
      'deleted projection at $target cannot be revived by text or visibility',
      () async {
        final f = await _fixture(
          prepare: (snapshot) {
            final stream = snapshot.messageStream;
            final record = stream.messages[target];
            final link = stream.turnLinks.single;
            return snapshot.copyWith(
              messageStream: ChatMessageStream(
                messages: [
                  for (final item in stream.messages)
                    item.id == record.id
                        ? item.withLegacyText('', hidden: true, deleted: true)
                        : item,
                ],
                openingMessageId: stream.openingMessageId,
                openingVisibility: target == 0
                    ? ChatMessageVisibility.deleted
                    : stream.openingVisibility,
                turnLinks: [
                  ChatTurnLink(
                    state: link.state.withVisibility(
                      user: target == 2 ? ChatMessageVisibility.deleted : null,
                      assistant: target == 3
                          ? ChatMessageVisibility.deleted
                          : null,
                    ),
                    userMessageId: link.userMessageId,
                    assistantMessageId: link.assistantMessageId,
                  ),
                ],
                chatMetadata: stream.chatMetadata,
                characterVariables: stream.characterVariables,
              ),
            );
          },
        );
        for (final patch in [
          {'message_id': target, 'message': 'revived'},
          {'message_id': target, 'is_hidden': false},
        ]) {
          await expectLater(
            f.dispatch('chat.set', _set(1, [patch])),
            _state('unavailable'),
          );
        }
        expect(f.repository.guardedWrites, 0);
        expect(
          f.model.currentSession!.messageStream.messages[target].mes,
          isEmpty,
        );
      },
    );
  }

  for (final state in const [
    ChatReply(
      text: 'reply-a',
      status: ChatTurnStatus.complete,
      sampling: SamplingParameters(temperature: 0.4, maxTokens: 1024),
    ),
    ChatReply(
      text: 'reply-a',
      status: ChatTurnStatus.complete,
      resourcePins: [],
    ),
    ChatReply(text: 'reply-a', status: ChatTurnStatus.stopped),
    ChatReply(
      text: 'reply-a',
      status: ChatTurnStatus.failed,
      failure: ChatFailureKind.timeout,
    ),
  ].indexed) {
    test(
      'reply text edit cannot silently discard source state ${state.$1}',
      () async {
        final f = await _fixture(
          prepare: (snapshot) {
            final turn = snapshot.turns.single;
            return snapshot.copyWith(
              turns: [
                ChatTurn.withReplies(
                  id: turn.id,
                  userText: turn.userText,
                  replies: [state.$2, turn.replies[1]],
                ),
              ],
            );
          },
        );
        // 正文编辑保留源回复的状态与冻结元数据，不静默丢弃授权信息。
        expect(
          await f.dispatch(
            'chat.set',
            _set(1, [
              {
                'message_id': 3,
                'swipes': ['changed-a', 'reply-b'],
              },
            ]),
          ),
          {'revision': 2},
        );
        expect(f.repository.guardedWrites, 1);
        final edited = f
            .model
            .currentSession!
            .messageStream
            .projectTurns()
            .single
            .replies
            .first;
        expect(edited.text, 'changed-a');
        expect(edited.status, state.$2.status);
        expect(edited.failure, state.$2.failure);
        expect(edited.sampling, state.$2.sampling);
        expect(edited.resourcePins, state.$2.resourcePins);
        // Switching candidates without editing text retains the original state.
        expect(
          await f.dispatch(
            'chat.set',
            _set(2, [
              {'message_id': 3, 'swipe_id': 1},
            ], opId: 'set-switch'),
          ),
          {'revision': 3},
        );
        final saved = f.repository.memory.records['session-card']!;
        final restored = ChatSessionMapper.decode(
          ChatSessionMapper.encodeBytes(saved),
          fileId: saved.id,
        );
        expect(
          restored.turns.single.replies.first,
          state.$2.withEditedText('changed-a'),
        );
        expect(restored.messageStream.messages[3].selectedVariables, {'b': 2});
      },
    );
  }

  test(
    'failed swipe save leaves no receipt and the exact operation can retry',
    () async {
      final f = await _fixture();
      final params = _set(1, [
        {
          'message_id': 3,
          'swipes': ['retry-a', 'reply-b'],
        },
      ]);
      f.repository.fail = true;
      await expectLater(f.dispatch('chat.set', params), throwsStateError);
      expect(f.model.currentSession!.messageStream.messages[3].swipes, [
        'reply-a',
        'reply-b',
      ]);
      expect(f.repository.memory.records['session-card']!.revision, 1);
      f.repository.fail = false;
      expect(await f.dispatch('chat.set', params), {'revision': 2});
      expect(await f.dispatch('chat.set', params), {'revision': 2});
      expect(f.repository.guardedWrites, 2);
    },
  );

  for (final invalidation in ['request', 'repository CAS']) {
    test('$invalidation fails closed during a pending swipe save', () async {
      final f = await _fixture();
      final gate = Completer<void>();
      f.repository.gate = gate.future;
      final params = _set(1, [
        {
          'message_id': 3,
          'swipes': ['late-a', 'reply-b'],
        },
      ]);
      final pending = f.dispatch('chat.set', params);
      final rejected = expectLater(pending, throwsStateError);
      await f.repository.entered.future;
      expect(f.model.currentSession!.messageStream.messages[3].mes, 'reply-a');
      await expectLater(f.dispatch('chat.set', params), _state('busy'));
      final committed = f.repository.memory.records['session-card']!;
      final competing = invalidation == 'repository CAS'
          ? ChatSessionMapper.decode(
              utf8.encode(
                jsonEncode({
                  ...ChatSessionMapper.encode(committed),
                  'revision': 2,
                  'draft': 'other writer',
                }),
              ),
              fileId: committed.id,
            )
          : committed;
      f.repository.memory.records['session-card'] = competing;
      if (invalidation == 'request') f.rendererCurrent = false;
      gate.complete();
      await rejected;
      expect(f.repository.memory.records['session-card'], same(competing));
      expect(f.model.currentSession!.revision, 1);
      expect(f.model.currentSession!.messageStream.messages[3].mes, 'reply-a');
      expect(f.repository.guardedWrites, 1);
    });
  }

  test(
    'real flush failure is surfaced and stale requests cannot flush',
    () async {
      final f = await _fixture();
      f.model.setDraft('dirty');
      f.repository.memory.failSave = true;
      await expectLater(
        f.dispatch('state.flush', {'revision': 2}),
        throwsStateError,
      );
      await expectLater(
        f.dispatch('state.flush', {'revision': 1}),
        throwsStateError,
      );
    },
  );
}

Map<String, Object?> _vars(int revision, Map<String, Object?> values) => {
  'opId': '1',
  'expectedRevision': revision,
  'target': {'type': 'message', 'message_id': 3, 'swipe_id': 0},
  'variables': values,
};

ChatCardScriptHost _structuralHost(_Fixture fixture) {
  final host = ChatCardScriptHost(
    chat: ChatCardSessionAdapter(fixture.model),
    isCurrent: () => true,
    isAuthorized: () => fixture.authorized,
    enableStructuralWrites: true,
    confirmStructural: (proposal, {required isCurrent, required revoked}) =>
        isCurrent(),
  );
  addTearDown(host.dispose);
  return host;
}

Map<String, Object?> _create(int revision) => {
  'opId': 'create',
  'expectedRevision': revision,
  'messages': [
    {
      'role': 'assistant',
      'name': 'Fake',
      'is_hidden': false,
      'swipe_id': 0,
      'swipes': ['fake added'],
      'swipes_data': [
        {'fake': 1},
      ],
      'swipes_info': [
        {'note': true},
      ],
    },
  ],
};

ChatCardScriptRequestContext _context({
  String document = 'one',
  int messageIndex = 3,
  Future<void>? revoked,
  DateTime? deadline,
}) => ChatCardScriptRequestContext(
  messageIndex: messageIndex,
  documentId: document,
  isCurrent: () => true,
  deadline: deadline ?? DateTime.now().add(const Duration(seconds: 10)),
  revoked: revoked ?? Completer<void>().future,
);

CompatibilityScriptIdentity _identity() => (
  sessionId: 'session-card',
  epoch: 1,
  generation: 1,
  frameId: 'fake-frame',
  documentUrl: 'https://fake.invalid/frame',
  revision: 1,
  requestId: 1,
  requestLeaseId: 'a' * 48,
  documentLeaseId: 'b' * 48,
);

Matcher _state(String code) =>
    throwsA(isA<StateError>().having((error) => error.message, 'code', code));

Map<String, Object?> _set(
  int revision,
  List<Map<String, Object?>> patches, {
  String opId = 'set',
}) => {
  'opId': opId,
  'expectedRevision': revision,
  'messages': patches,
};

Future<_Fixture> _fixture({
  bool selectedOnly = false,
  ModelConnection? connection,
  ChatSessionSnapshot Function(ChatSessionSnapshot)? prepare,
}) async {
  final repository = _GuardedRepository();
  final snapshot = storageSnapshot(
    id: 'session-card',
    turns: [
      ChatTurn.withReplies(
        id: 'turn-card',
        userText: 'question',
        replies: const [
          ChatReply(
            text: 'reply-a',
            status: ChatTurnStatus.complete,
            variableReleaseRanges: [(start: 0, end: 7)],
          ),
          ChatReply(
            text: 'reply-b',
            status: ChatTurnStatus.complete,
            variableReleaseRanges: [(start: 0, end: 7)],
          ),
        ],
      ),
    ],
  );
  final stream = snapshot.messageStream;
  final reply = stream.messages.last;
  final prepared = snapshot.copyWith(
    messageStream: stream.copyWith(
      messages: [
        stream.messages.first,
        ChatMessageRecord(
          id: 'msg-system',
          role: ChatMessageRole.system,
          name: '',
          hidden: true,
          mes: 'unprojected',
          createdAt: snapshot.createdAt,
        ),
        stream.messages[1],
        ChatMessageRecord(
          id: reply.id,
          role: reply.role,
          name: reply.name,
          hidden: false,
          mes: reply.mes,
          createdAt: reply.createdAt,
          swipes: reply.swipes,
          variables: const [
            {'a': 1},
            {'b': 2},
          ],
          swipeInfo: const [
            {'aInfo': true},
            {'bInfo': true},
          ],
          extra: const {'imported': true},
        ),
      ],
      chatMetadata: const {
        'variables': {'base': 1},
        'unrelated': {'keep': true},
      },
      turnLinks: selectedOnly
          ? [
              ChatTurnLink(
                state: ChatTurn.withReplies(
                  id: stream.turnLinks.single.state.id,
                  userText: '',
                  replies: const [ChatReply(status: ChatTurnStatus.stopped)],
                ),
                userMessageId: stream.turnLinks.single.userMessageId,
                assistantMessageId: stream.turnLinks.single.assistantMessageId,
              ),
            ]
          : stream.turnLinks,
    ),
  );
  repository.memory.records['session-card'] =
      prepare?.call(prepared) ?? prepared;
  repository.memory.records['session-other'] = storageSnapshot(
    id: 'session-other',
  );
  final generation = MemoryChatGenerationRepository();
  final model = ChatViewModel(
    connections: MemoryModelConnectionRepository()..connection = connection,
    generation: generation,
    sessions: repository,
  );
  await model.ready;
  model.openSession('session-card');
  final fixture = _Fixture(model, repository, generation);
  addTearDown(() async {
    model.dispose();
    await generation.dispose();
  });
  return fixture;
}

final class _Fixture {
  _Fixture(this.model, this.repository, this.generation) {
    host = ChatCardScriptHost(
      chat: ChatCardSessionAdapter(model),
      isCurrent: () => true,
      isAuthorized: () => authorized,
    );
  }
  final ChatViewModel model;
  final _GuardedRepository repository;
  final MemoryChatGenerationRepository generation;
  late final ChatCardScriptHost host;
  bool authorized = true;
  bool rendererCurrent = true;
  Future<Object?> dispatch(
    String method,
    Map<String, Object?> params, {
    String document = 'one',
  }) => host.dispatch(
    method,
    params,
    messageIndex: 3,
    documentId: document,
    requestCurrent: () => rendererCurrent,
  );
}

final class _GuardedRepository
    implements ChatSessionRepository, ChatSessionGuardedWrite {
  final memory = MemoryChatSessionRepository();
  Future<void>? gate;
  final entered = Completer<void>();
  bool fail = false;
  int guardedWrites = 0;
  @override
  Future<ChatSessionsLoadResult> loadAll() => memory.loadAll();
  @override
  Future<void> save(ChatSessionSnapshot snapshot) => memory.save(snapshot);
  @override
  Future<bool> saveGuarded(
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) async {
    guardedWrites++;
    if (!entered.isCompleted) entered.complete();
    await gate;
    if (!isCurrent() ||
        memory.records[snapshot.id]?.revision != expectedRevision) {
      return false;
    }
    if (fail) throw StateError('save_failed');
    // Exercise the real document boundary even though this repository uses no
    // disk: a structurally invalid snapshot must not become a successful save.
    memory.records[snapshot.id] = ChatSessionMapper.decode(
      ChatSessionMapper.encodeBytes(snapshot),
      fileId: snapshot.id,
      recoverInterrupted: false,
    );
    return true;
  }
}

/// 只实现普通保存，不提供会话守卫写入能力的仓库。
final class _ReadWriteOnlySessions implements ChatSessionRepository {
  final memory = MemoryChatSessionRepository();
  @override
  Future<ChatSessionsLoadResult> loadAll() => memory.loadAll();
  @override
  Future<void> save(ChatSessionSnapshot snapshot) => memory.save(snapshot);
}
