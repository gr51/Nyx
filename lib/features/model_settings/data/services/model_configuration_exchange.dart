// 严格交换模型目录和请求体参数，仅保留头名称并兼容旧版无凭据文档。
import 'dart:convert';
import 'package:nyx/domain/services/opaque_id.dart';
import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_connection_validation.dart';
import '../../domain/models/model_provider.dart';
import '../../domain/models/model_reference.dart';
import '../../domain/models/model_request_parameters_validation.dart';
import '../../domain/models/model_routing_group.dart';
import '../../domain/services/model_configuration_validation.dart';

abstract final class ModelConfigurationExchange {
  static const maxBytes = 1024 * 1024;
  static String encode(ModelConfiguration value) {
    ModelConfigurationValidation.check(value);
    final output = jsonEncode({
      'format': 'nyx-model-configuration', 'version': 3,
      'contextTokens': value.contextTokens,
      'providers': [for (final provider in value.providers) {
        'id': provider.id, 'name': provider.name, 'baseUrl': _endpoint(provider.baseUrl), 'modelIds': provider.modelIds,
        'headers': provider.headers.keys.toList(), 'extraBody': provider.extraBody,
      }],
      'groups': [for (final group in value.groups) {
        'id': group.id, 'name': group.name, 'strategy': group.strategy.name,
        'members': [for (final ref in group.members) _referenceJson(ref)],
        'picked': group.picked == null ? null : _referenceJson(group.picked!), 'maxAttempts': group.maxAttempts,
      }],
    });
    if (utf8.encode(output).length > maxBytes) _invalid();
    return output;
  }
  static Map<String, String> _referenceJson(ModelReference ref) => {'providerId': ref.providerId, 'modelId': ref.modelId};

  static ModelConfiguration parse(List<int> bytes) {
    try {
      return _parse(bytes);
    } on ModelRequestParametersFailure {
      rethrow;
    } catch (_) {
      // Decoder exceptions can include the source document and its parameters.
      _invalid();
    }
  }

  static ModelConfiguration _parse(List<int> bytes) {
    if (bytes.isEmpty || bytes.length > maxBytes) _invalid();
    final source = utf8.decode(bytes);
    _checkJson(source);
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic>) _invalid();
    final version = decoded['version'];
    if (decoded['format'] != 'nyx-model-configuration' ||
        version is! int || version < 1 || version > 3) {
      _invalid();
    }
    final root = _map(decoded, {
      'format', 'version', 'providers', 'groups',
      if (version >= 3) 'contextTokens',
    });
    final contextTokens = version >= 3 ? root['contextTokens'] : null;
    if (contextTokens != null && contextTokens is! int) _invalid();
    final ids = <String, String>{};
    final providers = <ModelProvider>[];
    for (final entry in _list(root['providers'], 32)) {
      final item = _map(entry, {
        'id', 'name', 'baseUrl', 'modelIds',
        if (version >= 2) 'headers',
        if (version >= 2) 'extraBody',
      });
      final old = _string(item['id'], 96);
      if (!ModelConfigurationValidation.validId(old) || ids.containsKey(old)) _invalid();
      final id = 'import-${newOpaqueId()}';
      ids[old] = id;
      providers.add(ModelProvider(id: id, name: _string(item['name'], 80),
        baseUrl: _endpoint(_string(item['baseUrl'], 2048)), apiKey: '',
        headers: version >= 2 ? _headers(item['headers']) : const {},
        extraBody: version >= 2 ? _extraBody(item['extraBody']) : const {},
        modelIds: [for (final model in _list(item['modelIds'], 512)) _string(model, 256)]));
    }
    ModelReference reference(Object? raw) {
      final item = _map(raw, {'providerId', 'modelId'});
      final provider = ids[_string(item['providerId'], 96)];
      if (provider == null) _invalid();
      return ModelReference(providerId: provider, modelId: _string(item['modelId'], 256));
    }
    final groups = <ModelRoutingGroup>[];
    final groupIds = <String>{};
    for (final entry in _list(root['groups'], 64)) {
      final item = _map(entry, {'id', 'name', 'strategy', 'members', 'picked', 'maxAttempts'});
      final old = _string(item['id'], 96);
      if (!ModelConfigurationValidation.validId(old) || !groupIds.add(old)) _invalid();
      final strategy = ModelRoutingStrategy.values.where((value) => value.name == item['strategy']).firstOrNull;
      if (strategy == null || item['maxAttempts'] is! int) _invalid();
      groups.add(ModelRoutingGroup(id: 'import-${newOpaqueId()}', name: _string(item['name'], 80),
        members: [for (final value in _list(item['members'], 8)) reference(value)],
        strategy: strategy, picked: item['picked'] == null ? null : reference(item['picked']),
        maxAttempts: item['maxAttempts'] as int));
    }
    final configuration = ModelConfiguration(
      providers: providers,
      groups: groups,
      contextTokens: contextTokens as int?,
    );
    ModelConfigurationValidation.check(configuration);
    return configuration;
  }

  static String _endpoint(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasAuthority || uri.authority.contains('@') ||
        uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment ||
        ModelConnectionValidation.normalizeBaseUrl(value) != value) {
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
      // Validate before hashing, and reject exact duplicates before a map
      // collapses them. The shared validator handles case-folded duplicates.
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
    return value;
  }
  static Map<String, dynamic> _map(Object? value, Set<String> keys) {
    if (value is! Map<String, dynamic> || value.length != keys.length || !keys.every(value.containsKey)) _invalid();
    return value;
  }
  static List<dynamic> _list(Object? value, int max) {
    if (value is! List || value.length > max) _invalid();
    return value;
  }
  static String _string(Object? value, int max) {
    if (value is! String || value.isEmpty || value.length > max) _invalid();
    return value;
  }

  // Detect duplicate object keys and nesting before the JSON decoder collapses them.
  static void _checkJson(String source) {
    final stack = <Set<String>?>[];
    var i = 0;
    while (i < source.length) {
      final char = source[i++];
      if (char == '{' || char == '[') {
        stack.add(char == '{' ? <String>{} : null);
        if (stack.length > 16) _invalid();
      } else if (char == '}' || char == ']') {
        if (stack.isEmpty || (stack.last == null) != (char == ']')) _invalid();
        stack.removeLast();
      } else if (char == '"') {
        final start = i - 1;
        var escaped = false, closed = false;
        while (i < source.length) {
          final current = source[i++];
          if (escaped) { escaped = false; }
          else if (current == r'\') { escaped = true; }
          else if (current == '"') { closed = true; break; }
        }
        if (!closed) _invalid();
        var next = i;
        while (next < source.length && ' \t\r\n'.contains(source[next])) { next++; }
        if (next < source.length && source[next] == ':') {
          if (stack.isEmpty || stack.last == null || !stack.last!.add(jsonDecode(source.substring(start, i)) as String)) _invalid();
        }
      }
    }
    if (stack.isNotEmpty) _invalid();
  }
  static Never _invalid() => throw const FormatException('Invalid model configuration exchange');
}
