// 首次启动且未配置任何模型连接时写入默认接口与模型，并记录一次性标记避免覆盖用户删除操作。
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_provider.dart';
import '../../domain/models/model_reference.dart';
import '../../domain/models/model_target.dart';
import '../../domain/repositories/model_connection_repository.dart';

abstract final class NyxDefaultModelConfiguration {
  static const defaultProviderId = 'nyx-default-free-ai';
  static const defaultProviderName = 'Free AI';
  static const defaultBaseUrl = 'https://api.free.ai/v1';
  static const defaultApiKey = '';
  static const defaultModelId = 'qwen-coder';

  static const secondaryProviderId = 'nyx-default-kilo-gateway';
  static const secondaryProviderName = 'Kilo AI Gateway';
  static const secondaryBaseUrl = 'https://ai-gateway.kilo.ai/api/v1';
  static const secondaryApiKey = '';
  static const secondaryModelId = 'kilo-auto/free';

  static const _markerDirName = 'app-state-v1';
  static const _markerFileName = 'nyx-default-model-seed-v1.json';

  /// 当模型配置为空且尚未初始化时写入默认连接并返回最新配置；已配置或已初始化过时返回 null。
  static Future<ModelConfiguration?> seedIfEmpty(
    ModelConnectionRepository repository, {
    Future<Directory> Function() documentsDirectory =
        getApplicationDocumentsDirectory,
  }) async {
    final marker = await _markerFile(documentsDirectory);
    if (await marker.exists()) return null;

    final current = await repository.loadConfiguration();
    if (current.providers.isNotEmpty ||
        current.groups.isNotEmpty ||
        current.currentTarget != null) {
      await _writeMarker(marker);
      return null;
    }

    final provider = ModelProvider(
      id: defaultProviderId,
      name: defaultProviderName,
      baseUrl: defaultBaseUrl,
      apiKey: defaultApiKey,
      modelIds: const [defaultModelId],
      streaming: false,
    );
    final secondaryProvider = ModelProvider(
      id: secondaryProviderId,
      name: secondaryProviderName,
      baseUrl: secondaryBaseUrl,
      apiKey: secondaryApiKey,
      modelIds: const [secondaryModelId],
      streaming: false,
    );
    final updated = await repository.commitConfiguration(
      ModelConfiguration(
        revision: current.revision,
        providers: [provider, secondaryProvider],
        groups: current.groups,
        currentTarget: const DirectModelTarget(
          ModelReference(
            providerId: defaultProviderId,
            modelId: defaultModelId,
          ),
        ),
        contextTokens: current.contextTokens,
        purposeTargets: current.purposeTargets,
      ),
      expectedRevision: current.revision,
    );
    await _writeMarker(marker);
    return updated;
  }

  static Future<File> _markerFile(
    Future<Directory> Function() documentsDirectory,
  ) async {
    final root = await documentsDirectory();
    return File('${root.path}/$_markerDirName/$_markerFileName');
  }

  static Future<void> _writeMarker(File marker) async {
    await marker.parent.create(recursive: true);
    await marker.writeAsString(
      jsonEncode(<String, Object?>{
        'version': 1,
        'providerId': defaultProviderId,
        'modelId': defaultModelId,
      }),
      flush: true,
    );
  }
}
