// 在应用外壳内装配记忆向量库、按用途解析的 embedding 与索引服务，并统一关闭自有资源。
import 'package:nyx/features/memory/data/repositories/sqlite_memory_vector_repository.dart';
import 'package:nyx/features/memory/data/services/model_memory_embedder_resolver.dart';
import 'package:nyx/features/memory/domain/repositories/memory_vector_repository.dart';
import 'package:nyx/features/memory/domain/services/memory_vector_indexer.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';

final class AppMemoryServices {
  AppMemoryServices({
    required ModelConnectionRepository connections,
    MemoryVectorRepository? vectors,
  }) : vectors = vectors ?? SqliteMemoryVectorRepository() {
    final resolver = ModelMemoryEmbedderResolver(connections);
    indexer = MemoryVectorIndexer(
      vectors: this.vectors,
      resolveEmbedder: () async {
        final encoder = await resolver.resolve();
        if (encoder == null) return null;
        // 外壳在备份恢复后会重建；磁盘派生缓存必须重新核对会话原文。
        await (_invalidating ??= this.vectors.markAllStale());
        return encoder;
      },
    );
  }

  final MemoryVectorRepository vectors;
  late final MemoryVectorIndexer indexer;
  Future<void>? _invalidating;
  Future<void>? _closing;

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    await indexer.close();
    await vectors.close();
  }
}
