// 验证增量索引、模型切换失效、插件挂载点和后台索引关闭时序。
import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/memory/data/repositories/sqlite_memory_vector_repository.dart';
import 'package:nyx/features/memory/domain/models/memory_vector_settings.dart';
import 'package:nyx/features/memory/domain/services/memory_vector_indexer.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/variables/reply_variable_projection.dart';

import '../support/memory_vector_fixtures.dart';

void main() {
  late SqliteMemoryVectorRepository vectors;
  late FakeMemoryEmbedder encoder;
  late MemoryVectorIndexer indexer;
  setUp(() {
    vectors = SqliteMemoryVectorRepository.withExecutor(
      NativeDatabase.memory(),
    );
    encoder = FakeMemoryEmbedder();
    indexer = MemoryVectorIndexer(
      vectors: vectors,
      resolveEmbedder: () async => encoder,
    );
  });
  tearDown(() async {
    await indexer.close();
    await vectors.close();
    ReplyVariableProjection.uninstall('memory-vector-test');
  });

  test('未变化片段不重算，新增摘要只计算新增内容', () async {
    final session = vectorSession();
    await indexer.index(session);
    final calls = encoder.calls.length;
    await indexer.index(session);
    expect(encoder.calls, hasLength(calls));
    await indexer.index(session, summaries: ['新的长期摘要']);
    expect(encoder.calls.last, ['新的长期摘要']);
    expect(await vectors.loadHashes(session.id), hasLength(2));
    await indexer.index(session);
    expect(await vectors.loadHashes(session.id), hasLength(1));
  });

  test('切换模型后旧索引不能召回，重建后模型与维度更新', () async {
    final session = vectorSession();
    await indexer.index(session);
    encoder.model = 'fake/model-b';
    encoder.vector = [0, 1, 0];
    final calls = encoder.calls.length;
    expect(
      await indexer.recall(
        sessionId: session.id,
        query: '查询',
        settings: const MemoryVectorSettings(),
        contextTexts: [],
      ),
      isEmpty,
    );
    expect(encoder.calls, hasLength(calls));
    await indexer.index(session);
    final state = (await vectors.loadState(session.id))!;
    expect(state.model, 'fake/model-b');
    expect(state.dims, 3);
    expect(state.needsRebuild, isFalse);
    expect(
      await indexer.recall(
        sessionId: session.id,
        query: '查询',
        settings: const MemoryVectorSettings(),
        contextTexts: [],
      ),
      hasLength(1),
    );
  });

  test('显式标记失效后不召回，即使原文相同也完整重建', () async {
    final session = vectorSession();
    await indexer.index(session);
    await vectors.markStale(session.id);
    expect(
      await indexer.recall(
        sessionId: session.id,
        query: '查询',
        settings: const MemoryVectorSettings(),
        contextTexts: [],
      ),
      isEmpty,
    );
    final calls = encoder.calls.length;
    await indexer.index(session);
    expect(encoder.calls.length, calls + 1);
    expect((await vectors.loadState(session.id))!.needsRebuild, isFalse);
  });

  test('非法 embedding 不发布可用索引，下一次可重试', () async {
    final session = vectorSession();
    encoder.vector = [0, 0];
    await indexer.index(session);
    expect((await vectors.loadState(session.id))!.needsRebuild, isTrue);
    encoder.vector = [1, 0];
    await indexer.index(session);
    expect((await vectors.loadState(session.id))!.needsRebuild, isFalse);
  });

  test('同名模型的查询维度变化先失效再重建', () async {
    final session = vectorSession();
    await indexer.index(session);
    encoder.vector = [1, 0, 0];
    expect(
      await indexer.recall(
        sessionId: session.id,
        query: '查询',
        settings: const MemoryVectorSettings(),
        contextTexts: [],
      ),
      isEmpty,
    );
    expect((await vectors.loadState(session.id))!.needsRebuild, isTrue);
    await indexer.index(session);
    expect((await vectors.loadState(session.id))!.dims, 3);
  });

  test('未配置或禁用时不调用 embedding，且不借用别的会话', () async {
    await indexer.index(vectorSession());
    encoder.calls.clear();
    expect(
      await indexer.recall(
        sessionId: 'other-session',
        query: '查询',
        settings: const MemoryVectorSettings(),
        contextTexts: [],
      ),
      isEmpty,
    );
    expect(
      await indexer.recall(
        sessionId: 'vector-session',
        query: '查询',
        settings: const MemoryVectorSettings(enabled: false),
        contextTexts: [],
      ),
      isEmpty,
    );
    final disabled = MemoryVectorIndexer(
      vectors: vectors,
      resolveEmbedder: () async => null,
    );
    await disabled.index(vectorSession());
    expect(encoder.calls, isEmpty);
    await disabled.close();
  });

  test('仅通过核心挂载点剥离指令后建立向量', () async {
    ReplyVariableProjection.install(
      owner: 'memory-vector-test',
      sessionId: 'vector-session',
      create: () => throw UnimplementedError('索引不需要变量投影实例'),
      strip: (text) => text.replaceAll('<private-command>', ''),
    );
    final session = vectorSession()..opening = '公开正文<private-command>';
    await indexer.index(session);
    expect(encoder.calls.single, ['公开正文']);
  });

  test('后台队列接收会话快照，不把稍后的修改纳入已排队索引', () async {
    final session = vectorSession();
    indexer.scheduleIndex(session);
    session.opening = '排队之后才修改的正文';
    for (var i = 0; i < 100 && encoder.calls.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(encoder.calls.single, ['合成开场白']);
  });

  test('消息被编辑、隐藏或摘要删除后，重建前也不召回旧数据', () async {
    final session = vectorSession();
    await indexer.index(session, summaries: ['已删除的摘要']);
    session.opening = '编辑后的开场白';
    expect(
      await indexer.recall(
        sessionId: session.id,
        query: '查询',
        settings: const MemoryVectorSettings(),
        contextTexts: [],
        currentSession: session,
      ),
      isEmpty,
    );
  });

  test('排除已在上下文的命中后再按 top-K 取数', () async {
    final session = vectorSession();
    await indexer.index(session, summaries: ['旧事一', '旧事二']);
    final hits = await indexer.recall(
      sessionId: session.id,
      query: '查询',
      settings: const MemoryVectorSettings(topK: 1),
      contextTexts: ['合成开场白'],
    );
    expect(hits.single.chunk.text, '旧事一');
    final candidates = await indexer.recall(
      sessionId: session.id,
      query: '查询',
      settings: const MemoryVectorSettings(topK: 1),
      contextTexts: [],
      deferLimitToInjection: true,
    );
    expect(candidates, hasLength(3));
  });

  test('close 等待已启动的工作，之后不再接受索引', () async {
    final gate = Completer<void>();
    encoder.barrier = gate.future;
    indexer.scheduleIndex(vectorSession());
    while (encoder.calls.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    var closed = false;
    final closing = indexer.close().then((_) => closed = true);
    await Future<void>.delayed(Duration.zero);
    expect(closed, isFalse);
    gate.complete();
    await closing;
    indexer.scheduleIndex(vectorSession('after-close'));
    expect(encoder.calls, hasLength(1));
  });

  test('隐藏的用户或角色消息不进入索引', () async {
    final session = vectorSession()..opening = '';
    session.appendTurn(
      const ChatTurn(
        id: 'turn-1',
        userText: '隐藏输入',
        assistantText: '可见回复',
        userVisibility: ChatMessageVisibility.hidden,
        status: ChatTurnStatus.complete,
      ),
    );
    await indexer.index(session);
    expect(encoder.calls.single, ['可见回复']);
  });
}
