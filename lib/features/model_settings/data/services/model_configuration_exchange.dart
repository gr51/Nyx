// 严格交换无凭据模型配置与按用途目标，并为全量备份保留身份、目标和请求字段。
import 'dart:convert';

import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_connection_validation.dart';
import '../../domain/models/model_provider.dart';
import '../../domain/models/model_protocol.dart';
import '../../domain/models/model_reference.dart';
import '../../domain/models/model_request_parameters_validation.dart';
import '../../domain/models/model_routing_group.dart';
import '../../domain/models/model_target.dart';
import '../../domain/models/model_usage_purpose.dart';
import '../../domain/services/model_configuration_validation.dart';
import '../../domain/services/model_credential_guard.dart';
import 'model_reference_mapper.dart';

final class ModelConfigurationExchangeLimit extends FormatException {
  const ModelConfigurationExchangeLimit()
    : super('Model configuration exchange exceeds limits');
}

abstract final class ModelConfigurationExchange {
  static const maxBytes = 1024 * 1024;

  static String encode(ModelConfiguration value) {
    ModelConfigurationValidation.check(value);
    return _encode(value, backup: false);
  }

  static String encodeBackup(ModelConfiguration value) {
    ModelConfigurationValidation.check(value);
    return _encode(value, backup: true);
  }

  static String _encode(ModelConfiguration value, {required bool backup}) {
    final output = jsonEncode({
      'format': backup ? 'nyx-model-backup' : 'nyx-model-configuration',
      'version': 4,
      'contextTokens': value.contextTokens,
      'providers': [
        for (final provider in value.providers)
          {
            'id': provider.id,
            'name': provider.name,
            'baseUrl': _endpoint(provider.baseUrl, allowPrivate: backup),
            'modelIds': provider.modelIds,
            // Header values are credentials. Only validated names cross this boundary.
            'headers': provider.headers.keys.toList(),
            'extraBody': _withoutCredentials(provider.extraBody),
            'protocol': provider.protocol.name,
            'reasoningEffort': provider.reasoningEffort.name,
            'thinkingMode': provider.thinkingMode.name,
            if (provider.defaultUserAgent != DefaultUserAgent.browser)
              'defaultUserAgent': provider.defaultUserAgent.name,
            if (!provider.streaming) 'streaming': provider.streaming,
            if (provider.modelStreaming.isNotEmpty)
              'modelStreaming': provider.modelStreaming,
            if (provider.modelContextTokens.isNotEmpty)
              'modelContextTokens': provider.modelContextTokens,
            if (provider.requestTimeoutSeconds != null)
              'requestTimeoutSeconds': provider.requestTimeoutSeconds,
          },
      ],
      'groups': [
        for (final group in value.groups)
          {
            'id': group.id,
            'name': group.name,
            'strategy': group.strategy.name,
            'members': [for (final ref in group.members) _referenceJson(ref)],
            'picked': group.picked == null
                ? null
                : _referenceJson(group.picked!),
            'maxAttempts': group.maxAttempts,
          },
      ],
      if (backup)
        'currentTarget': ModelReferenceMapper.target(value.currentTarget),
      if (value.purposeTargets.isNotEmpty)
        'purposeTargets': ModelReferenceMapper.purposeTargets(
          value.purposeTargets,
        ),
    });
    // A credential copied into a name, URL path or arbitrary body value must
    // fail closed too, including secrets belonging to a different provider.
    final secrets = ModelCredentialGuard.variants([
      for (final provider in value.providers)
        ...[provider.apiKey, ...provider.headers.values],
    ]);
    for (final secret in secrets) {
      final encoded = jsonEncode(secret);
      if (output.contains(encoded.substring(1, encoded.length - 1))) {
        _invalid();
      }
    }
    if (utf8.encode(output).length > maxBytes) {
      throw const ModelConfigurationExchangeLimit();
    }
    return output;
  }

  static Map<String, String> _referenceJson(ModelReference ref) => {
    'providerId': ref.providerId,
    'modelId': ref.modelId,
  };

  static ModelConfiguration parse(List<int> bytes) =>
      _parseSafely(bytes, backup: false);

  static ModelConfiguration parseBackup(List<int> bytes) =>
      _parseSafely(bytes, backup: true);

  static ModelConfiguration _parseSafely(
    List<int> bytes, {
    required bool backup,
  }) {
    try {
      return _parse(bytes, backup: backup);
    } on ModelConfigurationExchangeLimit {
      rethrow;
    } on ModelRequestParametersFailure {
      rethrow;
    } catch (_) {
      // Parser exceptions can carry their source; expose only a fixed message.
      _invalid();
    }
  }

  static ModelConfiguration _parse(List<int> bytes, {required bool backup}) {
    if (bytes.length > maxBytes) {
      throw const ModelConfigurationExchangeLimit();
    }
    final decoded = decodeStrictJson(bytes, maxBytes: maxBytes);
    if (decoded is! Map<String, dynamic>) {
      _invalid();
    }
    final versionValue = decoded['version'];
    if (decoded['format'] !=
            (backup ? 'nyx-model-backup' : 'nyx-model-configuration') ||
        versionValue is! int ||
        versionValue < 1 ||
        versionValue > 4) {
      _invalid();
    }
    final version = versionValue;
    // 按用途目标为后加的可选键，旧文件缺少时全部沿用当前目标。
    final hasPurposes = version >= 4 && decoded.containsKey('purposeTargets');
    final root = _map(decoded, {
      'format',
      'version',
      'providers',
      'groups',
      if (version >= 3) 'contextTokens',
      if (backup) 'currentTarget',
      if (hasPurposes) 'purposeTargets',
    });
    final contextTokens = version >= 3 ? root['contextTokens'] : null;
    if (contextTokens != null && contextTokens is! int) {
      _invalid();
    }
    final ids = <String, String>{};
    final providers = <ModelProvider>[];
    for (final entry in _list(root['providers'], 32)) {
      // 请求超时为后加的可选键，旧文件缺少时沿用默认值。
      final hasTimeout =
          version >= 4 &&
          entry is Map<String, dynamic> &&
          entry.containsKey('requestTimeoutSeconds');
      final hasDefaultUserAgent =
          version >= 4 &&
          entry is Map<String, dynamic> &&
          entry.containsKey('defaultUserAgent');
      final hasStreaming =
          version >= 4 &&
          entry is Map<String, dynamic> &&
          entry.containsKey('streaming');
      final hasModelStreaming =
          version >= 4 &&
          entry is Map<String, dynamic> &&
          entry.containsKey('modelStreaming');
      final hasModelContextTokens =
          version >= 4 &&
          entry is Map<String, dynamic> &&
          entry.containsKey('modelContextTokens');
      final item = _map(entry, {
        'id',
        'name',
        'baseUrl',
        'modelIds',
        if (version >= 2) 'headers',
        if (version >= 2) 'extraBody',
        if (version >= 4) 'protocol',
        if (version >= 4) 'reasoningEffort',
        if (version >= 4) 'thinkingMode',
        if (hasDefaultUserAgent) 'defaultUserAgent',
        if (hasStreaming) 'streaming',
        if (hasModelStreaming) 'modelStreaming',
        if (hasModelContextTokens) 'modelContextTokens',
        if (hasTimeout) 'requestTimeoutSeconds',
      });
      final timeout = hasTimeout ? item['requestTimeoutSeconds'] : null;
      if (timeout != null && timeout is! int) {
        _invalid();
      }
      final streaming = hasStreaming ? item['streaming'] : true;
      if (streaming is! bool) {
        _invalid();
      }
      final modelStreaming = hasModelStreaming
          ? _modelStreaming(item['modelStreaming'])
          : const <String, bool>{};
      final modelContextTokens = hasModelContextTokens
          ? _modelContextTokens(item['modelContextTokens'])
          : const <String, int>{};
      final old = _string(item['id'], 96);
      if (!ModelConfigurationValidation.validId(old) || ids.containsKey(old)) {
        _invalid();
      }
      final id = backup ? old : 'import-${newOpaqueId()}';
      ids[old] = id;
      providers.add(
        ModelProvider(
          id: id,
          name: _string(item['name'], 80),
          baseUrl: _endpoint(
            _string(item['baseUrl'], 2048),
            allowPrivate: backup,
          ),
          apiKey: '',
          headers: version >= 2 ? _headers(item['headers']) : const {},
          extraBody: version >= 2 ? _extraBody(item['extraBody']) : const {},
          protocol: version >= 4
              ? ModelProtocol.values.byName(_string(item['protocol'], 40))
              : ModelProtocol.openAiChat,
          reasoningEffort: version >= 4
              ? ReasoningEffort.values.byName(
                  _string(item['reasoningEffort'], 16),
                )
              : ReasoningEffort.auto,
          thinkingMode: version >= 4
              ? ThinkingMode.values.byName(_string(item['thinkingMode'], 16))
              : ThinkingMode.auto,
          defaultUserAgent: hasDefaultUserAgent
              ? DefaultUserAgent.fromStoredName(
                  _string(item['defaultUserAgent'], 16),
                )
              : DefaultUserAgent.browser,
          streaming: streaming,
          modelStreaming: modelStreaming,
          modelContextTokens: modelContextTokens,
          requestTimeoutSeconds: timeout as int?,
          modelIds: [
            for (final model in _list(item['modelIds'], 512))
              _string(model, 256),
          ],
        ),
      );
    }

    ModelReference reference(Object? raw) {
      final item = _map(raw, {'providerId', 'modelId'});
      final provider = ids[_string(item['providerId'], 96)];
      if (provider == null) {
        _invalid();
      }
      return ModelReference(
        providerId: provider,
        modelId: _string(item['modelId'], 256),
      );
    }

    final groups = <ModelRoutingGroup>[];
    final groupIds = <String, String>{};
    for (final entry in _list(root['groups'], 64)) {
      final item = _map(entry, {
        'id',
        'name',
        'strategy',
        'members',
        'picked',
        'maxAttempts',
      });
      final old = _string(item['id'], 96);
      if (!ModelConfigurationValidation.validId(old) ||
          groupIds.containsKey(old)) {
        _invalid();
      }
      final groupId = backup ? old : 'import-${newOpaqueId()}';
      groupIds[old] = groupId;
      final strategy = ModelRoutingStrategy.values
          .where((value) => value.name == item['strategy'])
          .firstOrNull;
      if (strategy == null || item['maxAttempts'] is! int) {
        _invalid();
      }
      groups.add(
        ModelRoutingGroup(
          id: groupId,
          name: _string(item['name'], 80),
          members: [
            for (final value in _list(item['members'], 8)) reference(value),
          ],
          strategy: strategy,
          picked: item['picked'] == null ? null : reference(item['picked']),
          maxAttempts: item['maxAttempts'] as int,
        ),
      );
    }
    ModelTarget remapTarget(ModelTarget target) => switch (target) {
      DirectModelTarget(reference: final ref) => DirectModelTarget(
        reference(ModelReferenceMapper.reference(ref)),
      ),
      RoutingModelTarget(:final groupId) => RoutingModelTarget(
        groupIds[groupId] ?? _invalid(),
      ),
    };
    final purposes = hasPurposes
        ? <ModelUsagePurpose, ModelTarget>{
            for (final entry in ModelReferenceMapper.readPurposeTargets(
              root['purposeTargets'],
            ).entries)
              entry.key: remapTarget(entry.value),
          }
        : const <ModelUsagePurpose, ModelTarget>{};
    final configuration = ModelConfiguration(
      providers: providers,
      groups: groups,
      contextTokens: contextTokens as int?,
      currentTarget: backup
          ? ModelReferenceMapper.readTarget(root['currentTarget'])
          : null,
      purposeTargets: purposes,
    );
    ModelConfigurationValidation.check(configuration);
    return configuration;
  }

  static String _endpoint(String value, {required bool allowPrivate}) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.authority.contains('@') ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (allowPrivate
                ? ModelConnectionValidation.normalizeBaseUrl(value)
                : ModelConnectionValidation.normalizePublicBaseUrl(value)) !=
            value) {
      _invalid();
    }
    return value;
  }

  static Map<String, String> _headers(Object? value) {
    if (value is! List) {
      _invalid();
    }
    if (value.length > ModelProvider.maxHeaders) {
      throw const ModelRequestParametersFailure(
        ModelRequestParametersFailureKind.tooManyHeaders,
      );
    }
    final result = <String, String>{};
    for (final name in value) {
      if (name is! String) {
        throw const ModelRequestParametersFailure(
          ModelRequestParametersFailureKind.invalidHeaderName,
        );
      }
      ModelRequestParametersValidation.normalizeHeaders({name: ''});
      if (result.containsKey(name)) {
        throw const ModelRequestParametersFailure(
          ModelRequestParametersFailureKind.duplicateHeaderName,
        );
      }
      result[name] = '';
    }
    return ModelRequestParametersValidation.normalizeHeaders(result);
  }

  static Map<String, Object?> _extraBody(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const ModelRequestParametersFailure(
        ModelRequestParametersFailureKind.extraBodyNotObject,
      );
    }
    final validated = ModelRequestParametersValidation.normalizeExtraBody(value);
    return ModelRequestParametersValidation.normalizeExtraBody(
      _withoutCredentials(validated),
    );
  }

  static Map<String, Object?> _withoutCredentials(Map<String, Object?> value) => {
    for (final entry in value.entries)
      if (!_credentialKey(entry.key))
        entry.key: _withoutCredentialValue(entry.value),
  };

  static Object? _withoutCredentialValue(Object? value) => switch (value) {
    Map<String, Object?>() => _withoutCredentials(value),
    List() => [for (final item in value) _withoutCredentialValue(item)],
    _ => value,
  };

  static bool _credentialKey(String key) => const {
    'apikey',
    'xapikey',
    'authorization',
    'proxyauthorization',
    'accesstoken',
    'refreshtoken',
    'idtoken',
    'token',
    'password',
    'secret',
    'clientsecret',
    'credentials',
    'credential',
    'auth',
    'xgoogapikey',
    'accesskey',
    'accesskeyid',
    'secretaccesskey',
    'cookie',
    'setcookie',
    'bearer',
    'jwt',
  }.contains(key.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), ''));

  static Map<String, bool> _modelStreaming(Object? value) {
    if (value is! Map<String, dynamic> || value.length > 512) {
      _invalid();
    }
    final result = <String, bool>{};
    for (final entry in value.entries) {
      if (entry.key.isEmpty || entry.key.length > 256 || entry.value is! bool) {
        _invalid();
      }
      result[entry.key] = entry.value as bool;
    }
    return result;
  }

  static Map<String, int> _modelContextTokens(Object? value) {
    if (value is! Map<String, dynamic> || value.length > 512) {
      _invalid();
    }
    final result = <String, int>{};
    for (final entry in value.entries) {
      if (entry.key.isEmpty ||
          entry.key.length > 256 ||
          entry.value is! int ||
          (entry.value as int) < 1 ||
          (entry.value as int) > ModelConfiguration.maxContextTokens) {
        _invalid();
      }
      result[entry.key] = entry.value as int;
    }
    return result;
  }

  static Map<String, dynamic> _map(Object? value, Set<String> keys) {
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !keys.every(value.containsKey)) {
      _invalid();
    }
    return value;
  }

  static List<dynamic> _list(Object? value, int max) {
    if (value is! List) {
      _invalid();
    }
    if (value.length > max) {
      throw const ModelConfigurationExchangeLimit();
    }
    return value;
  }

  static String _string(Object? value, int max) {
    if (value is! String || value.isEmpty) {
      _invalid();
    }
    if (value.length > max) {
      throw const ModelConfigurationExchangeLimit();
    }
    return value;
  }

  static Never _invalid() =>
      throw const FormatException('Invalid model configuration exchange');
}
