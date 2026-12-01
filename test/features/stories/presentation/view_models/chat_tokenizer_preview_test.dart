// 验证真实分词预览使用只读模型快照，轮询不提交，读取失败回退，过期异步结果丢弃。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/services/text_token_counter.dart';
import 'package:nyx/features/model_settings/data/services/bundled_tokenizer_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/domain/models/chat_routing.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/services/chat_token_counter.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/chat_message_edit_fixture.dart';
import '../../../../support/inline_regex_matcher.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

const _a = ModelReference(providerId: 'synthetic', modelId: 'gpt-4o');
const _b = ModelReference(providerId: 'synthetic', modelId: 'gpt-4');
const _target = RoutingModelTarget('synthetic-route');

ModelConfiguration _configuration() => ModelConfiguration(
  providers: [
    ModelProvider(
      id: 'synthetic',
      name: 'Synthetic',
      baseUrl: 'https://synthetic.invalid/v1',
      apiKey: 'synthetic-key',
      modelIds: ['gpt-4o', 'gpt-4'],
    ),
  ],
  groups: [
    ModelRoutingGroup(
      id: 'synthetic-route',
      name: 'Synthetic route',
      members: [_a, _b],
      strategy: ModelRoutingStrategy.roundRobin,
      picked: _a,
      version: 1,
      maxAttempts: 1,
    ),
  ],
  currentTarget: _target,
);

ChatSessionSnapshot _snapshot() {
  final original = messageEditSnapshot();
  return ChatSessionSnapshot(
    id: original.id,
    character: original.character,
    opening: original.opening,
    createdAt: original.createdAt,
    updatedAt: original.updatedAt,
    revision: original.revision,
    turns: original.turns,
    draft: '你好 world，这是本轮只读预览。',
    modelTarget: _target,
    routingCursors: [
      ChatRoutingCursor(
        groupId: 'synthetic-route',
        groupVersion: 1,
        nextIndex: 1,
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late BundledTokenizerProvider tokenizerProvider;
  setUpAll(() async {
    tokenizerProvider = await BundledTokenizerProvider.load();
  });

  for (final failLoad in [false, true]) {
    test(failLoad ? 'configuration failure keeps estimated preview available' : 'exact content uses next round-robin candidate without committing it', () async {
      final storage = MemoryChatSessionRepository();
      final snapshot = _snapshot();
      storage.records[snapshot.id] = snapshot;
      final connections = MemoryModelConnectionRepository()
        ..configuration = _configuration()
        ..failLoad = failLoad;
      final generation = MemoryChatGenerationRepository();
      final model = ChatViewModel(
        connections: connections,
        generation: generation,
        sessions: storage,
        resources: MemoryResourceCatalogRepository(),
        regexMatcher: InlineRegexMatcher(),
        tokenizerProvider: tokenizerProvider,
      );
      addTearDown(() async {
        model.dispose();
        await model.flush();
        await generation.dispose();
      });
      await model.ready;
      model.openSession(snapshot.id);
      await model.flush();
      final before = model.currentSession!.snapshot();
      final saves = storage.saveAttempts;
      final preview = await model.previewCurrentRequest(
        model.capturePromptPreview()!,
      );
      expect(preview, isNotNull);
      expect(preview!.omitted, isFalse);
      expect(preview.contentTokensExact, !failLoad);
      final registry = tokenizerProvider.forConfiguration(
        connections.configuration,
      );
      final binding = registry.resolve(
        reference: _b,
        connection: connections.configuration.providers.single.connectionFor(
          _b.modelId,
        ),
      );
      final counts = countRequestTokens(
        preview.messages.map((message) => message.content),
        counter: chatTokenCounter(failLoad ? null : binding),
      );
      expect(preview.contentTokens, counts.content.value);
      expect(preview.estimatedTokens, counts.total.value);
      expect(counts.total.isExact, isFalse);
      expect(connections.loadAttempts, 1);
      expect(connections.saveAttempts, 0);
      expect(connections.fetchAttempts, 0);
      expect(generation.calls, isEmpty);
      expect(storage.saveAttempts, saves);
      expect(model.currentSession!.routingCursors, before.routingCursors);
      expect(model.currentSession!.modelTarget, before.modelTarget);
      expect(model.currentSession!.revision, before.revision);
      expect(model.currentSession!.worldbookTiming, before.worldbookTiming);
      expect(model.draft, before.draft);
      expect(connections.configuration.currentTarget, _target);
    });
  }

  test(
    'a draft change while configuration is loading discards the old preview',
    () async {
      final storage = MemoryChatSessionRepository();
      final snapshot = _snapshot();
      storage.records[snapshot.id] = snapshot;
      final barrier = Completer<ModelConfiguration>();
      final connections = MemoryModelConnectionRepository()
        ..configurationLoadBarrier = barrier.future;
      final generation = MemoryChatGenerationRepository();
      final model = ChatViewModel(
        connections: connections,
        generation: generation,
        sessions: storage,
        resources: MemoryResourceCatalogRepository(),
        regexMatcher: InlineRegexMatcher(),
      );
      addTearDown(() async {
        model.dispose();
        await model.flush();
        await generation.dispose();
      });
      await model.ready;
      model.openSession(snapshot.id);
      final future = model.previewCurrentRequest(model.capturePromptPreview()!);
      for (var i = 0; i < 20 && connections.loadAttempts == 0; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(connections.loadAttempts, 1);
      model.setDraft('新草稿');
      barrier.complete(_configuration());
      expect(await future, isNull);
      expect(generation.calls, isEmpty);
      expect(connections.saveAttempts, 0);
      expect(connections.fetchAttempts, 0);
      expect(model.draft, '新草稿');
    },
  );
}
