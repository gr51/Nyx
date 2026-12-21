// 从模型设置读取「记忆向量」用途的连接，生成 OpenAI 兼容或 Gemini 的 embedding 调用器。
import 'package:http/http.dart' as http;
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/models/model_usage_purpose.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';

import '../../domain/repositories/memory_embedder.dart';
import 'http_memory_embedder.dart';

final class ModelMemoryEmbedderResolver implements MemoryEmbedderResolver {
  const ModelMemoryEmbedderResolver(this.connections, {this.clientFactory});

  final ModelConnectionRepository connections;
  final http.Client Function()? clientFactory;

  @override
  Future<MemoryEmbedder?> resolve() async {
    final ModelConfiguration configuration;
    try {
      configuration = await connections.loadConfiguration();
    } catch (_) {
      return null;
    }
    return resolveFrom(configuration, clientFactory: clientFactory);
  }

  /// 路由组取手动选中的成员，否则取第一个成员；embedding 不轮询，保证同一会话向量可比。
  static MemoryEmbedder? resolveFrom(
    ModelConfiguration configuration, {
    http.Client Function()? clientFactory,
  }) {
    final ModelReference? reference = switch (configuration.resolveTargetFor(
      ModelUsagePurpose.embedding,
    )) {
      DirectModelTarget(:final reference) => reference,
      RoutingModelTarget(:final groupId) => () {
        final group = configuration.group(groupId);
        return group?.picked ?? group?.members.firstOrNull;
      }(),
      null => null,
    };
    if (reference == null) return null;
    final connection = configuration.connection(reference);
    if (connection == null ||
        connection.protocol == ModelProtocol.anthropicMessages) {
      return null;
    }
    return HttpMemoryEmbedder(
      model: '${reference.providerId}/${reference.modelId}',
      connection: connection,
      clientFactory: clientFactory,
    );
  }
}
