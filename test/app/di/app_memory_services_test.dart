// 验证应用层向量服务按记忆用途解析模型、延迟启动，并随外壳生命周期关闭。
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/app/di/app_memory_services.dart';
import 'package:nyx/features/memory/data/repositories/sqlite_memory_vector_repository.dart';
import 'package:nyx/features/memory/data/services/model_memory_embedder_resolver.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/models/model_usage_purpose.dart';

import '../../features/memory/support/memory_vector_fixtures.dart';
import '../../support/memory_model_connection_repository.dart';

const chat = DirectModelTarget(
  ModelReference(providerId: 'synthetic', modelId: 'chat'),
);
const embedding = DirectModelTarget(
  ModelReference(providerId: 'synthetic', modelId: 'embedding'),
);

ModelConfiguration configuration({
  bool assigned = true,
  ModelProtocol protocol = ModelProtocol.openAiChat,
}) => ModelConfiguration(
  providers: [
    ModelProvider(
      id: 'synthetic',
      name: '合成供应商',
      baseUrl: 'https://example.invalid/v1',
      apiKey: 'synthetic-key',
      modelIds: ['chat', 'embedding'],
      protocol: protocol,
    ),
  ],
  currentTarget: chat,
  purposeTargets: {if (assigned) ModelUsagePurpose.embedding: embedding},
);

void main() {
  test('embedding 未指定时不回退聊天模型，支持 OpenAI/Gemini，拒绝 Anthropic', () {
    expect(
      ModelMemoryEmbedderResolver.resolveFrom(configuration(assigned: false)),
      isNull,
    );
    for (final protocol in [
      ModelProtocol.openAiChat,
      ModelProtocol.geminiGenerateContent,
    ]) {
      expect(
        ModelMemoryEmbedderResolver.resolveFrom(
          configuration(protocol: protocol),
        )!.model,
        'synthetic/embedding',
      );
    }
    expect(
      ModelMemoryEmbedderResolver.resolveFrom(
        configuration(protocol: ModelProtocol.anthropicMessages),
      ),
      isNull,
    );
  });

  test('应用构造不读取设置；首次解析仅一次失效缓存，close 幂等', () async {
    final connections = MemoryModelConnectionRepository()
      ..configuration = configuration();
    final vectors = SqliteMemoryVectorRepository.withExecutor(
      NativeDatabase.memory(),
    );
    final state = await vectors.reset(
      'old-session',
      model: 'synthetic/embedding',
    );
    await vectors.finish('old-session', removed: {}, epoch: state.epoch);
    final service = AppMemoryServices(
      connections: connections,
      vectors: vectors,
    );
    expect(connections.loadAttempts, 0);
    try {
      expect(
        (await service.indexer.resolveEmbedder())!.model,
        'synthetic/embedding',
      );
      final invalid = (await vectors.loadState('old-session'))!;
      expect(invalid.needsRebuild, isTrue);
      await service.indexer.resolveEmbedder();
      expect((await vectors.loadState('old-session'))!.epoch, invalid.epoch);
    } finally {
      await service.close();
      await service.close();
    }
    await expectLater(vectors.loadState('old-session'), throwsStateError);
  });

  test('未配置时索引器直接退出且不打开派生库', () async {
    final connections = MemoryModelConnectionRepository();
    final vectors = SqliteMemoryVectorRepository.withExecutor(
      NativeDatabase.memory(),
    );
    final service = AppMemoryServices(
      connections: connections,
      vectors: vectors,
    );
    await service.indexer.index(vectorSession());
    expect(await vectors.loadState('vector-session'), isNull);
    await service.close();
  });
}
