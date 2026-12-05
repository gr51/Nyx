// 验证脚本按钮按会话与脚本归属持久化、提示注入的登记与撤销，以及元数据白名单拒绝。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_session_adapter.dart';
import 'package:nyx/features/tavern_helper_plugin/presentation/services/chat_card_script_host.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('script.buttons.set 只替换自己脚本的按钮并回填快照', () async {
    final f = await _fixture();
    final host = _host(f.model);
    addTearDown(host.dispose);

    expect(
      await host.dispatchNativeTrusted(
        'script.buttons.set',
        {
          'script_id': 'child-a',
          'buttons': [
            {'name': '前往学校', 'visible': true},
            {'name': '隐藏项', 'visible': false},
          ],
        },
        request: _context(messageIndex: 2),
      ),
      {'revision': f.model.currentSession!.revision},
    );
    await host.dispatchNativeTrusted(
      'script.buttons.set',
      {
        'script_id': 'child-b',
        'buttons': [
          {'name': '商店', 'visible': true},
        ],
      },
      request: _context(messageIndex: 2),
    );
    final context = host.snapshot()['context'] as Map<String, Object?>;
    expect((context['script_buttons'] as Map).keys, {'child-a', 'child-b'});
    expect(host.visibleScriptButtons.map((item) => item.label), ['前往学校', '商店']);
    // 事件名与桥内 cyrb53 一致：`${script_id}_${hash(name)}`。
    expect(host.visibleScriptButtons.map((item) => item.id), [
      'child-a_643921586438526',
      'child-b_52414073568080',
    ]);

    // 单脚本清空只移除自己的条目。
    await host.dispatchNativeTrusted(
      'script.buttons.set',
      {'script_id': 'child-a', 'buttons': <Object?>[]},
      request: _context(messageIndex: 2),
    );
    final after = (host.snapshot()['context'] as Map)['script_buttons'] as Map;
    expect(after.keys, {'child-b'});
    // 其他会话元数据保持原样。
    expect(
      f.model.currentSession!.messageStream.chatMetadata.keys,
      containsAll(['variables', 'scriptButtons']),
    );
  });

  test('按钮写入拒绝未知参数、伪造卡片标识与已撤销的请求', () async {
    final f = await _fixture();
    final host = _host(f.model);
    addTearDown(host.dispose);

    await expectLater(
      host.dispatchNativeTrusted(
        'script.buttons.set',
        {
          'script_id': 'child-a',
          'buttons': const <Object?>[],
          'extra': true,
        },
        request: _context(messageIndex: 2),
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      host.dispatchNativeTrusted(
        'script.buttons.set',
        {
          'script_id': 'nyx-card-99',
          'buttons': const <Object?>[],
        },
        request: _context(messageIndex: 2),
      ),
      throwsA(isA<StateError>()),
    );
    final revoked = Completer<void>();
    final pending = host.dispatchNativeTrusted(
      'script.buttons.set',
      {
        'script_id': 'child-a',
        'buttons': [
          {'name': '过期', 'visible': true},
        ],
      },
      request: _context(messageIndex: 2, revoked: revoked.future),
    );
    revoked.complete();
    await expectLater(pending, throwsA(isA<StateError>()));
    expect(
      host.snapshot()['context'] is Map &&
          ((host.snapshot()['context'] as Map)['script_buttons'] as Map).isEmpty,
      isTrue,
    );
  });

  test('prompt.inject 登记注入并在撤回或撤销后清空', () async {
    final f = await _fixture();
    final host = _host(f.model);
    addTearDown(host.dispose);

    await host.dispatchNativeTrusted(
      'prompt.inject',
      {
        'action': 'inject',
        'once': false,
        'prompts': [
          {
            'id': 'nyx-prompt-1',
            'position': 'in_chat',
            'depth': 2,
            'role': 'system',
            'content': '记得保持角色语气',
          },
        ],
      },
      request: _context(messageIndex: 2),
    );
    expect(host.promptInjections.single.key, 'nyx-prompt-1');
    expect(host.promptInjections.single.depth, 2);

    await host.dispatchNativeTrusted(
      'prompt.inject',
      {
        'action': 'uninject',
        'ids': ['nyx-prompt-1'],
      },
      request: _context(messageIndex: 2),
    );
    expect(host.promptInjections, isEmpty);

    await host.dispatchNativeTrusted(
      'prompt.inject',
      {
        'action': 'inject',
        'once': true,
        'prompts': [
          {
            'id': 'nyx-prompt-2',
            'position': 'in_chat',
            'depth': 0,
            'role': 'system',
            'content': '一次性',
          },
        ],
      },
      request: _context(messageIndex: 2),
    );
    host.consumePromptInjections(host.promptInjections);
    expect(host.promptInjections, isEmpty);
  });

  test('commitCardScriptStream 只接受 scriptButtons 并保留其他元数据', () async {
    final f = await _fixture();
    final session = f.model.currentSession!;
    await expectLater(
      f.model.commitCardScriptStream(
        session.messageStream,
        metadataPatch: {
          'scriptButtons': const <String, Object?>{},
          'title': 'x',
        },
        expectedRevision: session.revision,
        isCurrent: () => true,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      f.model.commitCardScriptStream(
        session.messageStream,
        metadataPatch: {
          'scriptButtons': {
            'child-a': [
              {'name': '', 'visible': true},
            ],
          },
        },
        expectedRevision: session.revision,
        isCurrent: () => true,
      ),
      throwsA(isA<StateError>()),
    );
    final revision = await f.model.commitCardScriptStream(
      session.messageStream,
      metadataPatch: {
        'scriptButtons': {
          'child-a': [
            {'name': '继续', 'visible': true},
          ],
        },
      },
      expectedRevision: session.revision,
      isCurrent: () => true,
    );
    expect(revision, greaterThan(0));
    final metadata = f.model.currentSession!.messageStream.chatMetadata;
    expect(metadata['variables'], isA<Map<String, Object?>>());
    expect(
      (metadata['scriptButtons'] as Map)['child-a'],
      [
        {'name': '继续', 'visible': true},
      ],
    );
  });
}

ChatCardScriptHost _host(ChatViewModel model) => ChatCardScriptHost(
  chat: ChatCardSessionAdapter(model),
  isCurrent: () => true,
  isAuthorized: () => true,
);

ChatCardScriptRequestContext _context({
  int messageIndex = 2,
  Future<void>? revoked,
}) => ChatCardScriptRequestContext(
  messageIndex: messageIndex,
  documentId: 'one',
  isCurrent: () => true,
  deadline: DateTime.now().add(const Duration(seconds: 10)),
  revoked: revoked ?? Completer<void>().future,
);

Future<({ChatViewModel model, _GuardedRepository repository})> _fixture() async {
  final repository = _GuardedRepository();
  repository.memory.records['session-card'] = storageSnapshot(
    id: 'session-card',
    turns: [
      ChatTurn.withReplies(
        id: 'turn-card',
        userText: 'question',
        replies: const [
          ChatReply(text: 'reply-a', status: ChatTurnStatus.complete),
        ],
      ),
    ],
  );
  final generation = MemoryChatGenerationRepository();
  final model = ChatViewModel(
    connections: MemoryModelConnectionRepository(),
    generation: generation,
    sessions: repository,
  );
  await model.ready;
  model.openSession('session-card');
  addTearDown(() async {
    model.dispose();
    await generation.dispose();
  });
  return (model: model, repository: repository);
}

final class _GuardedRepository
    implements ChatSessionRepository, ChatSessionGuardedWrite {
  final memory = MemoryChatSessionRepository();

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
    if (!isCurrent() ||
        memory.records[snapshot.id]?.revision != expectedRevision) {
      return false;
    }
    memory.records[snapshot.id] = ChatSessionMapper.decode(
      ChatSessionMapper.encodeBytes(snapshot),
      fileId: snapshot.id,
      recoverInterrupted: false,
    );
    return true;
  }
}
