// 复用资源目录完整映射，保留原文、兼容字段与稳定身份。
import 'package:nyx/features/chat_resources/data/services/preset_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/regex_rule_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/worldbook_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';

import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

abstract final class NyxPluginResourceMapper {
  static ResourceKind catalogKind(NyxResourceKind kind) => switch (kind) {
    NyxResourceKind.worldbook => ResourceKind.worldbook,
    NyxResourceKind.regex => ResourceKind.regex,
    NyxResourceKind.preset => ResourceKind.preset,
  };

  static Map<String, Object?> encode(CatalogResource resource) =>
      switch (resource) {
        Worldbook() => WorldbookMapper.encode(resource),
        RegexRule() => RegexRuleMapper.encode(resource),
        Preset() => PresetMapper.encode(resource),
        _ => throw ArgumentError('不支持的插件资源类型'),
      };

  static CatalogResource decode(
    NyxResourceKind kind,
    Map<String, Object?> value,
  ) {
    final copy = _jsonMap(value);
    return switch (kind) {
      NyxResourceKind.worldbook => WorldbookMapper.decode(copy),
      NyxResourceKind.regex => RegexRuleMapper.decode(copy),
      NyxResourceKind.preset => PresetMapper.decode(copy),
    };
  }

  static CatalogResource draft(
    NyxResourceKind kind,
    Map<String, Object?> value,
  ) {
    final id = value['id'];
    if (id is! String || !ResourceCatalogLimits.validId(id)) {
      throw ArgumentError('新建资源需要合法 id');
    }
    final base = switch (kind) {
      NyxResourceKind.worldbook => WorldbookMapper.encode(
        Worldbook(id: id, name: '', entries: const []),
      ),
      NyxResourceKind.regex => RegexRuleMapper.encode(
        RegexRule(id: id, name: '', pattern: '', replacement: ''),
      ),
      NyxResourceKind.preset => PresetMapper.encode(newPresetDraft(id: id)),
    };
    final merged = <String, Object?>{
      ...base,
      ...value,
      'id': id,
      'revision': 0,
    };
    return decode(kind, merged);
  }

  /// Top-level patch, with strict complete mapper validation after merging.
  static CatalogResource patch(
    NyxResourceKind kind,
    CatalogResource current,
    Map<String, Object?> patch,
  ) {
    if ((patch.containsKey('id') && patch['id'] != current.id) ||
        (patch.containsKey('revision') &&
            patch['revision'] != current.revision)) {
      throw ArgumentError('更新不得修改资源身份或修订');
    }
    return decode(kind, {
      ...encode(current),
      ...patch,
      'id': current.id,
      'revision': current.revision,
    });
  }

  /// Deliberate allowlist: no URL, API key, headers, extra body or credentials.
  static Map<String, Object?>? model(
    ModelConfiguration value, {
    required bool inherited,
  }) {
    Map<String, Object?>? reference(ModelReference ref) {
      final provider = value.provider(ref.providerId);
      if (provider == null || !provider.modelIds.contains(ref.modelId)) {
        return null;
      }
      return {
        'providerId': ref.providerId,
        'providerName': provider.name,
        'modelId': ref.modelId,
        'protocol': provider.protocol.name,
        'streaming': provider.isStreaming(ref.modelId),
        'reasoningEffort': provider.reasoningEffort.name,
        'thinkingMode': provider.thinkingMode.name,
        'requestTimeoutSeconds': provider.requestTimeoutSeconds,
      };
    }

    final target = value.currentTarget;
    if (target == null || !value.contains(target)) return null;
    final Map<String, Object?> result;
    switch (target) {
      case DirectModelTarget():
        result = {'type': 'direct', ...?reference(target.reference)};
      case RoutingModelTarget():
        final group = value.group(target.groupId)!;
        result = {
          'type': 'routing',
          'id': group.id,
          'name': group.name,
          'strategy': group.strategy.name,
          'version': group.version,
          'maxAttempts': group.maxAttempts,
          'members': [for (final member in group.members) ?reference(member)],
          'picked': group.picked == null ? null : reference(group.picked!),
        };
    }
    return {
      'scope': 'session',
      'inherited': inherited,
      'revision': value.revision,
      'contextTokens': value.contextTokens,
      ...result,
    };
  }

  static Map<String, Object?> _jsonMap(Map<String, Object?> value) =>
      Map<String, Object?>.from(value);
}
