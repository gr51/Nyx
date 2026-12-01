// 验证真实聊天请求接收向量召回、失败降级和成功回复后的后台索引。
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/memory/data/repositories/sqlite_memory_vector_repository.dart';
import 'package:nyx/features/memory/domain/models/memory_settings.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/services/chat_memory_recall.dart';
import 'package:nyx/features/memory/domain/services/memory_vector_indexer.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../support/memory_chat_generation_repository.dart';
import '../../../support/memory_chat_session_repository.dart';
import '../../../support/memory_model_connection_repository.dart';
import '../support/memory_vector_fixtures.dart';

Future<void> waitUntil(bool Function() condition) async {
  for (var i = 0; i < 500; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  fail('等待合成异步操作完成超时');
}

void main() {
  late SqliteMemoryVectorRepository vectors;
  late FakeMemoryEmbedder encoder;
  late MemoryVectorIndexer indexer;
  late FakeVectorMemoryRepository memory;
  late MemoryChatGenerationRepository generation;
  late ChatViewModel model;

  setUp(() async {
    vectors = SqliteMemoryVectorRepository.withExecutor(
      NativeDatabase.memory(),
    );
    encoder = FakeMemoryEmbedder();
    indexer = MemoryVectorIndexer(
      vectors: vectors,
      resolveEmbedder: () async => encoder,
    );
    memory = FakeVectorMemoryRepository();
    generation = MemoryChatGenerationRepository();
    final connections = MemoryModelConnectionRepository()
      ..connection = const ModelConnection(
        baseUrl: 'https://example.invalid/v1',
        apiKey: 'synthetic',
        modelId: 'chat-model',
      );
    model = ChatViewModel(
      connections: connections,
      generation: generation,
      sessions: MemoryChatSessionRepository(),
      memory: memory,
      memoryVectors: indexer,
    );
    await model.ready;
    await model.selectCharacter(vectorCharacter);
  });
  tearDown(() async {
    model.dispose();
    await generation.dispose();
    await indexer.close();
    await vectors.close();
  });

  test('真实 send 路径把旧摘要召回加入发往 generation 的请求', () async {
    memory.entries[model.currentSession!.id] = [
      MemoryEntry(
        id: 'summary-one',
        content: '合成旧约定：雨天在钟楼见',
        createdAt: DateTime.utc(2026),
      ),
    ];
    await indexer.index(model.currentSession!, summaries: ['合成旧约定：雨天在钟楼见']);
    expect(model.send('你还记得旧约定吗'), isTrue);
    await waitUntil(() => generation.calls.isNotEmpty);
    final request = generation.calls.single.messages;
    expect(
      request.any((message) => message.content.contains('雨天在钟楼见')),
      isTrue,
    );
    expect(request.last.content, contains('你还记得旧约定吗'));
  });

  test('未配置 embedding 或其网络异常都不阻断真实发送', () async {
    await indexer.index(model.currentSession!);
    encoder.failure = StateError('fake embedding offline');
    expect(model.send('本轮输入仍应发送'), isTrue);
    await waitUntil(() => generation.calls.isNotEmpty);
    expect(generation.calls.single.messages.last.content, contains('本轮输入仍应发送'));
  });

  test('成功回复触发后台索引，包含当前会话的真实用户及角色消息', () async {
    expect(model.send('本轮用户合成正文'), isTrue);
    await waitUntil(() => generation.calls.isNotEmpty);
    final call = generation.calls.single;
    call.text('本轮角色合成回复');
    call.finish();
    await waitUntil(
      () => encoder.calls.any((batch) => batch.contains('本轮角色合成回复')),
    );
    expect(encoder.calls.expand((batch) => batch), contains('本轮用户合成正文'));
    final sessionId = model.currentSession!.id;
    await waitUntil(() => !model.busy);
    final hashes = await vectors.loadHashes(sessionId);
    expect(hashes, isNotEmpty);
    expect(await vectors.loadHashes('unrelated-session'), isEmpty);
  });

  test('召回继承会话注入深度及角色而不是强制工坊默认值', () async {
    memory.injection = const MemoryInjectionSettings(
      longTermEnabled: false,
      capacity: 4096,
      injectionDepth: 7,
      injectionRole: PromptRole.user,
    );
    memory.entries[model.currentSession!.id] = [
      MemoryEntry(
        id: 'summary-one',
        content: '可召回的历史',
        createdAt: DateTime.utc(2026),
      ),
    ];
    await indexer.index(model.currentSession!, summaries: ['可召回的历史']);
    final result = await loadChatMemoryRecall(
      repository: memory,
      indexer: indexer,
      session: model.currentSession!,
      currentInput: '问历史',
    );
    expect(result, isNotNull);
    expect(result!.depth, 7);
    expect(result.role, PromptRole.user);
  });

  test('空服务和危险会话 ID 均静默略过召回', () async {
    expect(
      await loadChatMemoryRecall(
        repository: memory,
        indexer: null,
        session: vectorSession(),
        currentInput: '问',
      ),
      isNull,
    );
    expect(
      await loadChatMemoryRecall(
        repository: memory,
        indexer: indexer,
        session: vectorSession('../invalid'),
        currentInput: '问',
      ),
      isNull,
    );
  });
}
