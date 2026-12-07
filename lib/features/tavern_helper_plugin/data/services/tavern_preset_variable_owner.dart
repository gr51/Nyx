// 将 Tavern Helper 的 preset 变量绑定到当前会话选中的真实预设文档，并以完整文档 CAS 持久化。
import 'dart:convert';

import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/stories/domain/models/variable_values.dart';

import 'tavern_variable_scope_document.dart';

/// 当前聊天的 preset 变量 owner。
///
/// 变量属于 [readCurrentPreset] 返回的会话资源正文。owner 不读取或镜像
/// `chatMetadata.scriptVariables`，也不把 global 预设正文当作当前会话预设。
final class TavernPresetVariableOwner
    implements NyxPluginConversationScopePorts {
  TavernPresetVariableOwner({required this.resources});

  final NyxPluginResourceDocumentPorts Function() resources;
  final _pins = <NyxPluginAccess, _PresetPin>{};

  static const _metadataKey = 'nyx_tavern_preset_variables';

  @override
  Future<Map<String, NyxPluginConversationScopeSnapshot>>
  readConversationScopes(NyxPluginAccess access) async {
    final document = await _readCurrentPreset(access);
    if (document == null) {
      _pins.remove(access);
      return const {};
    }
    final preset = _requirePreset(document);
    final scopeDocument = _readScopeDocument(preset);
    _pins[access] = _PresetPin.from(preset);
    return {
      'preset': NyxPluginConversationScopeSnapshot(
        revision: scopeDocument.revision,
        values: scopeDocument.values,
      ),
    };
  }

  @override
  Future<void> commitConversationScope(
    NyxPluginAccess access, {
    required String scope,
    required String? scopeId,
    required int expectedRevision,
    required String operationId,
    required String requestDigest,
    required Map<String, Object?> values,
    required void Function() checkCurrent,
    required void Function({int? sessionRevision}) onCommitted,
  }) async {
    if (scope != 'preset' || scopeId != null) {
      throw StateError('invalid');
    }
    final frozenValues = VariableValues(values).entries;
    final ports = resources();
    await access.runWithCurrentCheck(checkCurrent, () async {
      final current = await _readCurrentPreset(access);
      if (current == null) throw StateError('unavailable');
      final preset = _requirePreset(current);
      final pin = _pins[access];
      if (pin == null || !pin.matchesIdentity(preset)) {
        throw StateError('stale');
      }

      final scopeDocument = _readScopeDocument(preset);
      final committed = scopeDocument.commit(
        pluginId: access.pluginId,
        pluginDigest: access.digest,
        operationId: operationId,
        requestDigest: requestDigest,
        expectedRevision: expectedRevision,
        values: frozenValues,
      );
      if (committed.replay) {
        // A durable receipt is already the result of the same complete CAS.
        checkCurrent();
        _pins[access] = _PresetPin.from(preset);
        onCommitted();
        return;
      }

      final nextContent = _replaceScope(
        preset.content,
        values: frozenValues,
        metadata: committed.metadata,
      );
      // This is the final owner-side publication guard. The resource port then
      // performs the expected resource and catalog revision CAS atomically.
      checkCurrent();
      final saved = await ports.updateResourceDocument(
        access,
        NyxResourceKind.preset,
        preset.id,
        nextContent,
        NyxResourceScope.session,
        expectedRevision: preset.revision,
        expectedCatalogRevision: preset.catalogRevision,
        onCommitted: (revision) => onCommitted(sessionRevision: revision),
      );
      checkCurrent();
      final savedPreset = _requirePreset(saved);
      _pins[access] = _PresetPin.from(savedPreset);
    });
  }

  Future<NyxPluginResourceDocument?> _readCurrentPreset(
    NyxPluginAccess access,
  ) async {
    access.checkCurrent();
    final document = await resources().readCurrentPreset(access);
    access.checkCurrent();
    return document;
  }

  NyxPluginResourceDocument _requirePreset(NyxPluginResourceDocument document) {
    if (document.kind != NyxResourceKind.preset ||
        document.scope != NyxResourceScope.session ||
        document.id.isEmpty) {
      throw StateError('invalid');
    }
    return document;
  }

  TavernVariableScopeDocument _readScopeDocument(
    NyxPluginResourceDocument preset,
  ) {
    final root = _sourceDocument(preset.content);
    final extensions = _objectOrEmpty(root['extensions']);
    final helper = extensions['tavern_helper'];
    final values = VariableValues(_readVariables(helper)).entries;
    final metadata = extensions[_metadataKey];
    return TavernVariableScopeDocument.read(
      ownerId: _ownerId(preset),
      values: values,
      metadata: metadata,
      revision: preset.revision,
    );
  }

  String _ownerId(NyxPluginResourceDocument preset) =>
      '${preset.scope.name}:preset:${preset.id}';

  Map<String, Object?> _replaceScope(
    Map<String, Object?> content, {
    required Map<String, Object?> values,
    required Map<String, Object?> metadata,
  }) {
    final next = _copyMap(content);
    final source = _copyMap(next['stSource']);
    final document = _sourceDocument(next);
    final extensions = _objectOrEmpty(document['extensions']);
    extensions['tavern_helper'] = _replaceVariables(
      extensions['tavern_helper'],
      values,
    );
    extensions[_metadataKey] = metadata;
    document['extensions'] = extensions;
    source['document'] = jsonEncode(document);
    next['stSource'] = source;
    return next;
  }

  Map<String, Object?> _sourceDocument(Map<String, Object?> content) {
    final source = _copyMap(content['stSource']);
    final raw = source['document'];
    if (raw is! String || raw.isEmpty) throw StateError('unavailable');
    final decoded = jsonDecode(raw);
    if (decoded is! Map) throw StateError('invalid');
    return _copyMap(decoded);
  }

  Map<String, Object?> _objectOrEmpty(Object? value) {
    if (value == null) return <String, Object?>{};
    if (value is! Map) throw StateError('invalid');
    return _copyMap(value);
  }

  Map<String, Object?> _readVariables(Object? helper) {
    if (helper == null) return <String, Object?>{};
    final Object? raw;
    if (helper is Map) {
      raw = helper['variables'];
    } else if (helper is List) {
      raw = _pairValue(helper, 'variables');
    } else {
      throw StateError('invalid');
    }
    if (raw == null) return <String, Object?>{};
    if (raw is! Map) throw StateError('invalid');
    return _copyMap(raw);
  }

  Object? _replaceVariables(Object? helper, Map<String, Object?> values) {
    if (helper == null) return <String, Object?>{'variables': values};
    if (helper is Map) {
      final next = _copyMap(helper);
      next['variables'] = values;
      return next;
    }
    if (helper is List) {
      final next = <Object?>[
        for (final item in helper) _copyValue(item),
      ];
      for (var index = 0; index < next.length; index++) {
        final item = next[index];
        if (item is List &&
            item.length == 2 &&
            item.first == 'variables') {
          next[index] = <Object?>['variables', values];
          return next;
        }
      }
      next.add(<Object?>['variables', values]);
      return next;
    }
    throw StateError('invalid');
  }

  Object? _pairValue(List<Object?> pairs, String key) {
    for (final pair in pairs) {
      if (pair is List && pair.length == 2 && pair.first == key) {
        return pair[1];
      }
    }
    return null;
  }

  Map<String, Object?> _copyMap(Object? value) {
    if (value is! Map || value.keys.any((key) => key is! String)) {
      throw StateError('invalid');
    }
    return {
      for (final entry in value.entries)
        entry.key as String: _copyValue(entry.value),
    };
  }

  Object? _copyValue(Object? value) {
    if (value is Map) return _copyMap(value);
    if (value is List) return [for (final item in value) _copyValue(item)];
    return value;
  }
}

final class _PresetPin {
  const _PresetPin({
    required this.id,
    required this.scope,
    required this.catalogRevision,
  });

  factory _PresetPin.from(NyxPluginResourceDocument document) => _PresetPin(
    id: document.id,
    scope: document.scope,
    catalogRevision: document.catalogRevision,
  );

  final String id;
  final NyxResourceScope scope;
  final int catalogRevision;

  bool matchesIdentity(NyxPluginResourceDocument document) =>
      document.id == id &&
      document.scope == scope &&
      document.catalogRevision == catalogRevision;
}
