// 写入有总大小限制的第五版加密配置、默认上下文窗口、可选请求超时与按用途目标，并只读兼容旧版记录。
import 'dart:convert';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_configuration_failure.dart';
import '../../domain/models/model_connection.dart';
import '../../domain/models/model_connection_validation.dart';
import '../../domain/models/model_provider.dart';
import '../../domain/models/model_protocol.dart';
import '../../domain/models/model_reference.dart';
import '../../domain/models/model_routing_group.dart';
import '../../domain/models/model_target.dart';
import '../../domain/services/model_configuration_validation.dart';
import 'model_reference_mapper.dart';

abstract final class ModelConfigurationMapper {
  static const maxBytes = 512 * 1024;
  static const legacyProviderId = 'provider-legacy';

  static ModelConfiguration fromLegacy(ModelConnection value) {
    final normalized = ModelConnectionValidation.normalize(value);
    return ModelConfiguration(
      providers: [
        ModelProvider(
          id: legacyProviderId,
          name: '连接 1',
          baseUrl: normalized.baseUrl,
          apiKey: normalized.apiKey,
          modelIds: [normalized.modelId],
          headers: normalized.headers,
          extraBody: normalized.extraBody,
        ),
      ],
      currentTarget: DirectModelTarget(
        ModelReference(
          providerId: legacyProviderId,
          modelId: normalized.modelId,
        ),
      ),
    );
  }

  static ModelConfiguration decode(String? record) {
    if (record == null) return ModelConfiguration();
    try {
      _size(record);
      final root = jsonDecode(record);
      if (root is! Map<String, dynamic>) throw const FormatException();
      if (root['version'] is int && root['version'] == 1) {
        // Legacy writes always used these four fields. No read-time rewrite.
        final v1 = ModelReferenceMapper.object(root, {
          'version',
          'baseUrl',
          'apiKey',
          'modelId',
        });
        if (record.length > 32 * 1024) throw const FormatException();
        return fromLegacy(
          ModelConnection(
            baseUrl: ModelReferenceMapper.string(v1, 'baseUrl'),
            apiKey: ModelReferenceMapper.string(v1, 'apiKey'),
            modelId: ModelReferenceMapper.string(v1, 'modelId'),
          ),
        );
      }
      final version = root['version'];
      if (version is! int || version < 2 || version > 5) {
        throw const FormatException();
      }
      // 按用途目标为后加的可选键，缺少时全部沿用当前目标。
      final hasPurposes = version >= 5 && root.containsKey('purposeTargets');
      final v2 = ModelReferenceMapper.object(root, {
        'version',
        'revision',
        'providers',
        'groups',
        'currentTarget',
        if (version >= 4) 'contextTokens',
        if (hasPurposes) 'purposeTargets',
      });
      final contextTokens = version >= 4 ? v2['contextTokens'] : null;
      if (contextTokens != null && contextTokens is! int) {
        throw const FormatException();
      }
      final result = ModelConfiguration(
        contextTokens: contextTokens as int?,
        revision: ModelReferenceMapper.integer(v2, 'revision'),
        providers: ModelReferenceMapper.list(
          v2,
          'providers',
        ).map((entry) => _readProvider(entry, version)).toList(),
        groups: ModelReferenceMapper.list(
          v2,
          'groups',
        ).map(_readGroup).toList(),
        currentTarget: ModelReferenceMapper.readTarget(v2['currentTarget']),
        purposeTargets: hasPurposes
            ? ModelReferenceMapper.readPurposeTargets(v2['purposeTargets'])
            : const {},
      );
      ModelConfigurationValidation.check(result);
      return result;
    } catch (_) {
      throw const ModelConfigurationFailure(ModelConfigurationFailureKind.load);
    }
  }

  static String encode(ModelConfiguration value) {
    ModelConfigurationValidation.check(value);
    final record = jsonEncode({
      'version': 5,
      'contextTokens': value.contextTokens,
      'revision': value.revision,
      'providers': [
        for (final p in value.providers)
          {
            'id': p.id,
            'name': p.name,
            'baseUrl': p.baseUrl,
            'apiKey': p.apiKey,
            'modelIds': p.modelIds,
            'headers': p.headers,
            'extraBody': p.extraBody,
            'protocol': p.protocol.name,
            'reasoningEffort': p.reasoningEffort.name,
            'thinkingMode': p.thinkingMode.name,
            if (p.defaultUserAgent != DefaultUserAgent.browser)
              'defaultUserAgent': p.defaultUserAgent.name,
            if (!p.streaming) 'streaming': p.streaming,
            if (p.modelStreaming.isNotEmpty) 'modelStreaming': p.modelStreaming,
            if (p.modelContextTokens.isNotEmpty)
              'modelContextTokens': p.modelContextTokens,
            if (p.requestTimeoutSeconds != null)
              'requestTimeoutSeconds': p.requestTimeoutSeconds,
            if (p.maxRetries > 0) 'maxRetries': p.maxRetries,
          },
      ],
      'groups': [
        for (final g in value.groups)
          {
            'id': g.id,
            'name': g.name,
            'members': g.members.map(ModelReferenceMapper.reference).toList(),
            'strategy': g.strategy.name,
            'picked': g.picked == null
                ? null
                : ModelReferenceMapper.reference(g.picked!),
            'maxAttempts': g.maxAttempts,
            'version': g.version,
          },
      ],
      'currentTarget': ModelReferenceMapper.target(value.currentTarget),
      if (value.purposeTargets.isNotEmpty)
        'purposeTargets': ModelReferenceMapper.purposeTargets(
          value.purposeTargets,
        ),
    });
    _size(record);
    return record;
  }

  static ModelProvider _readProvider(Object? value, int version) {
    // 请求超时为后加的可选键，旧记录缺少时沿用默认值。
    final hasTimeout =
        version >= 5 &&
        value is Map<String, dynamic> &&
        value.containsKey('requestTimeoutSeconds');
    final hasDefaultUserAgent =
        version >= 5 &&
        value is Map<String, dynamic> &&
        value.containsKey('defaultUserAgent');
    final hasStreaming =
        version >= 5 &&
        value is Map<String, dynamic> &&
        value.containsKey('streaming');
    final hasModelStreaming =
        version >= 5 &&
        value is Map<String, dynamic> &&
        value.containsKey('modelStreaming');
    final hasModelContextTokens =
        version >= 5 &&
        value is Map<String, dynamic> &&
        value.containsKey('modelContextTokens');
    final hasMaxRetries =
        version >= 5 &&
        value is Map<String, dynamic> &&
        value.containsKey('maxRetries');
    final map = ModelReferenceMapper.object(value, {
      'id',
      'name',
      'baseUrl',
      'apiKey',
      'modelIds',
      if (version >= 3) 'headers',
      if (version >= 3) 'extraBody',
      if (version >= 5) 'protocol',
      if (version >= 5) 'reasoningEffort',
      if (version >= 5) 'thinkingMode',
      if (hasDefaultUserAgent) 'defaultUserAgent',
      if (hasStreaming) 'streaming',
      if (hasModelStreaming) 'modelStreaming',
      if (hasModelContextTokens) 'modelContextTokens',
      if (hasTimeout) 'requestTimeoutSeconds',
      if (hasMaxRetries) 'maxRetries',
    });
    final ids = ModelReferenceMapper.list(map, 'modelIds');
    final timeout = hasTimeout ? map['requestTimeoutSeconds'] : null;
    if (timeout != null && timeout is! int) throw const FormatException();
    final maxRetries = hasMaxRetries ? map['maxRetries'] : 0;
    if (maxRetries is! int) throw const FormatException();
    final streaming = hasStreaming ? map['streaming'] : true;
    if (streaming is! bool) throw const FormatException();
    if (ids.any((v) => v is! String)) throw const FormatException();
    return ModelProvider(
      id: ModelReferenceMapper.string(map, 'id'),
      name: ModelReferenceMapper.string(map, 'name'),
      baseUrl: ModelReferenceMapper.string(map, 'baseUrl'),
      apiKey: ModelReferenceMapper.string(map, 'apiKey'),
      modelIds: ids.cast<String>(),
      headers: version >= 3 ? _readHeaders(map['headers']) : const {},
      extraBody: version >= 3 ? _readExtraBody(map['extraBody']) : const {},
      protocol: version >= 5
          ? ModelProtocol.values.byName(
              ModelReferenceMapper.string(map, 'protocol'),
            )
          : ModelProtocol.openAiChat,
      reasoningEffort: version >= 5
          ? ReasoningEffort.values.byName(
              ModelReferenceMapper.string(map, 'reasoningEffort'),
            )
          : ReasoningEffort.auto,
      thinkingMode: version >= 5
          ? ThinkingMode.values.byName(
              ModelReferenceMapper.string(map, 'thinkingMode'),
            )
          : ThinkingMode.auto,
      defaultUserAgent: hasDefaultUserAgent
          ? DefaultUserAgent.fromStoredName(
              ModelReferenceMapper.string(map, 'defaultUserAgent'),
            )
          : DefaultUserAgent.browser,
      streaming: streaming,
      modelStreaming: hasModelStreaming
          ? _readModelStreaming(map['modelStreaming'])
          : const {},
      modelContextTokens: hasModelContextTokens
          ? _readModelContextTokens(map['modelContextTokens'])
          : const {},
      requestTimeoutSeconds: timeout as int?,
      maxRetries: maxRetries,
    );
  }

  static Map<String, bool> _readModelStreaming(Object? value) {
    if (value is! Map<String, dynamic> ||
        value.values.any((item) => item is! bool)) {
      throw const FormatException();
    }
    return value.cast<String, bool>();
  }

  static Map<String, int> _readModelContextTokens(Object? value) {
    if (value is! Map<String, dynamic> ||
        value.values.any((item) => item is! int)) {
      throw const FormatException();
    }
    return value.cast<String, int>();
  }

  static Map<String, String> _readHeaders(Object? value) {
    if (value is! Map<String, dynamic> ||
        value.values.any((item) => item is! String)) {
      throw const FormatException();
    }
    return value.cast<String, String>();
  }

  static Map<String, Object?> _readExtraBody(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException();
    }
    return value;
  }

  static ModelRoutingGroup _readGroup(Object? value) {
    final map = ModelReferenceMapper.object(value, {
      'id',
      'name',
      'members',
      'strategy',
      'picked',
      'maxAttempts',
      'version',
    });
    return ModelRoutingGroup(
      id: ModelReferenceMapper.string(map, 'id'),
      name: ModelReferenceMapper.string(map, 'name'),
      members: ModelReferenceMapper.list(
        map,
        'members',
      ).map(ModelReferenceMapper.readReference).toList(),
      strategy: ModelRoutingStrategy.values.byName(
        ModelReferenceMapper.string(map, 'strategy'),
      ),
      picked: map['picked'] == null
          ? null
          : ModelReferenceMapper.readReference(map['picked']),
      maxAttempts: ModelReferenceMapper.integer(map, 'maxAttempts'),
      version: ModelReferenceMapper.integer(map, 'version'),
    );
  }

  static void _size(String value) {
    if (value.length > maxBytes || utf8.encode(value).length > maxBytes) {
      throw const ModelConfigurationFailure(
        ModelConfigurationFailureKind.tooLarge,
      );
    }
  }
}
