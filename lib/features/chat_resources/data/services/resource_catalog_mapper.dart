// 严格映射有界本地目录 JSON，拒绝未知字段、重复键和不支持的版本。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/services/preset_rules.dart';
import '../../domain/services/regex_rules.dart';
import '../../domain/services/worldbook_rules.dart';
import 'bounded_resource_json.dart';
import 'catalog_json.dart';
import 'preset_mapper.dart';
import 'regex_rule_mapper.dart';
import 'worldbook_mapper.dart';

abstract final class ResourceCatalogMapper {
  static const int? maxBytes = null;
  // v8 adds regex script targets, source type and an opaque original document.
  // v9 adds bounded ST source archives alongside the editable preset projection.
  // v10 adds worldbook source documents and entry compatibility projections.
  // v11 adds the optional total context window to presets.
  // v12 adds ordered shared defaults and character-owned worldbook bindings.
  // v13 stores shared prompt definitions and native per-owner prompt orders.
  static const version = 13;

  static Object? decodeJson(List<int> bytes) {
    try {
      final source = utf8.decode(bytes);
      return decodeBoundedResourceJson(source, maxDepth: 8);
    } on ResourceJsonLimit {
      _fail(ResourceCatalogIssue.tooLarge);
    } catch (_) {
      _fail(ResourceCatalogIssue.corrupt);
    }
  }

  static ResourceCatalogSnapshot decode(List<int> bytes) {
    try {
      final root = decodeJson(bytes);
      if (root is! Map<String, dynamic> || root['version'] is! int) {
        _fail(ResourceCatalogIssue.corrupt);
      }
      final documentVersion = root['version'] as int;
      if (documentVersion < 1 || documentVersion > version) {
        _fail(ResourceCatalogIssue.unsupported);
      }
      // Version 1 called draft-only shortcuts "plugins". These values are
      // migrated only as text; no executable plugin or grant is created.
      final phraseKey = documentVersion == 1 ? 'plugins' : 'quickPhrases';
      final map = jsonObject(root, {
        'version',
        'revision',
        'defaultPresetId',
        if (root.containsKey('defaultWorldbookIds')) 'defaultWorldbookIds',
        if (root.containsKey('characterWorldbookBindings'))
          'characterWorldbookBindings',
        'presets',
        'worldbooks',
        'regexRules',
        phraseKey,
      });
      final defaultId = map['defaultPresetId'];
      if (defaultId != null && defaultId is! String) {
        throw const FormatException();
      }
      final snapshot = ResourceCatalogSnapshot(
        revision: jsonInt(map, 'revision'),
        defaultPresetId: defaultId as String?,
        defaultWorldbookIds: map.containsKey('defaultWorldbookIds')
            ? jsonStrings(map, 'defaultWorldbookIds')
            : const [],
        characterWorldbookBindings:
            map.containsKey('characterWorldbookBindings')
            ? decodeCharacterBindings(map['characterWorldbookBindings'])
            : const {},
        // Until version 3 a preset was one instruction without prompts.
        presets: jsonList(map, 'presets')
            .map(
              (value) => switch (documentVersion) {
                < 3 => PresetMapper.decodeLegacy(value),
                < 9 => PresetMapper.decodeV7(value),
                9 || 10 => PresetMapper.decodeV10(value),
                _ => PresetMapper.decode(value),
              },
            )
            .toList(),
        // Until version 4 an entry was keys, text and two switches.
        worldbooks: jsonList(map, 'worldbooks')
            .map(
              (value) => switch (documentVersion) {
                < 4 => WorldbookMapper.decodeLegacy(value),
                < 7 => WorldbookMapper.decodeV6(value),
                < 10 => WorldbookMapper.decodeV9(value),
                _ => WorldbookMapper.decode(value),
              },
            )
            .toList(),
        // Until version 5 a rule was a fixed-width pattern and its text.
        regexRules: jsonList(map, 'regexRules')
            .map(
              (value) => switch (documentVersion) {
                < 5 => RegexRuleMapper.decodeLegacy(value),
                5 => RegexRuleMapper.decodeV5(value),
                6 || 7 => RegexRuleMapper.decodeV6(value),
                _ => RegexRuleMapper.decode(value),
              },
            )
            .toList(),
        quickPhrases: jsonList(map, phraseKey).map(_quickPhrase).toList(),
      );
      validate(snapshot);
      return snapshot;
    } on ResourceCatalogException catch (error) {
      if (error.issue == ResourceCatalogIssue.invalid) {
        _fail(ResourceCatalogIssue.corrupt);
      }
      rethrow;
    } catch (_) {
      _fail(ResourceCatalogIssue.corrupt);
    }
  }

  static Uint8List encode(ResourceCatalogSnapshot snapshot) {
    validate(snapshot);
    final bytes = utf8.encode(
      jsonEncode({
        'version': version,
        'revision': snapshot.revision,
        'defaultPresetId': snapshot.defaultPresetId,
        'defaultWorldbookIds': snapshot.defaultWorldbookIds,
        'characterWorldbookBindings': encodeCharacterBindings(
          snapshot.characterWorldbookBindings,
        ),
        'presets': [for (final p in snapshot.presets) PresetMapper.encode(p)],
        'worldbooks': [
          for (final b in snapshot.worldbooks) WorldbookMapper.encode(b),
        ],
        'regexRules': [
          for (final r in snapshot.regexRules) RegexRuleMapper.encode(r),
        ],
        'quickPhrases': [
          for (final p in snapshot.quickPhrases) encodeQuickPhrase(p),
        ],
      }),
    );
    return Uint8List.fromList(bytes);
  }

  static void validate(ResourceCatalogSnapshot snapshot) {
    for (final kind in ResourceKind.values) {
      for (final resource in snapshot.resources(kind)) {
        validateResource(resource);
      }
    }
    validateCatalogInvariants(snapshot);
  }

  /// Validates catalog-level revision, ID uniqueness, defaults and worldbook
  /// bindings without re-validating every unchanged resource body.
  static void validateCatalogInvariants(ResourceCatalogSnapshot snapshot) {
    _revision(snapshot.revision);
    final ids = <String>{};
    for (final kind in ResourceKind.values) {
      final values = snapshot.resources(kind);
      for (final resource in values) {
        if (!ids.add(resource.id) ||
            resource.revision < 1 ||
            resource.revision > snapshot.revision) {
          _fail(ResourceCatalogIssue.invalid);
        }
      }
    }
    final defaultId = snapshot.defaultPresetId;
    if (defaultId != null && !snapshot.presets.any((p) => p.id == defaultId)) {
      _fail(ResourceCatalogIssue.invalid);
    }
    final worldbookIds = snapshot.worldbooks.map((book) => book.id).toSet();
    void bindingIds(List<String> values) {
      if (values.length > ResourceCatalogSnapshot.maxWorldbooksPerBinding) {
        _fail(ResourceCatalogIssue.tooLarge);
      }
      final seen = <String>{};
      for (final id in values) {
        _id(id);
        if (!seen.add(id) || !worldbookIds.contains(id)) {
          _fail(ResourceCatalogIssue.invalid);
        }
      }
    }

    bindingIds(snapshot.defaultWorldbookIds);
    for (final entry in snapshot.characterWorldbookBindings.entries) {
      _id(entry.key);
      final binding = entry.value;
      bindingIds([?binding.primaryId, ...binding.additionalIds]);
    }
  }

  static Map<String, Object?> encodeResource(CatalogResource resource) =>
      switch (resource) {
        Preset() => PresetMapper.encode(resource),
        Worldbook() => WorldbookMapper.encode(resource),
        RegexRule() => RegexRuleMapper.encode(resource),
        QuickPhrase() => encodeQuickPhrase(resource),
      };

  static CatalogResource decodeResource(ResourceKind kind, Object? value) =>
      switch (kind) {
        ResourceKind.preset => PresetMapper.decode(value),
        ResourceKind.worldbook => WorldbookMapper.decode(value),
        ResourceKind.regex => RegexRuleMapper.decode(value),
        ResourceKind.quickPhrase => _quickPhrase(value),
      };

  static Map<String, Object?> encodeQuickPhrase(QuickPhrase phrase) => {
    ..._base(phrase),
    'actionName': phrase.actionName,
    'text': phrase.text,
  };

  static Map<String, Object?> encodeCharacterBindings(
    Map<String, CharacterWorldbookBinding> bindings,
  ) => {
    for (final binding in bindings.entries)
      binding.key: {
        'primaryId': binding.value.primaryId,
        'additionalIds': binding.value.additionalIds,
      },
  };

  static Map<String, CharacterWorldbookBinding> decodeCharacterBindings(
    Object? value,
  ) {
    if (value is! Map<String, dynamic>) throw const FormatException();
    return {
      for (final entry in value.entries)
        entry.key: _characterBinding(entry.value),
    };
  }

  static CharacterWorldbookBinding _characterBinding(Object? value) {
    final map = jsonObject(value, {'primaryId', 'additionalIds'});
    return CharacterWorldbookBinding(
      primaryId: jsonOptional<String>(map, 'primaryId'),
      additionalIds: jsonStrings(map, 'additionalIds'),
    );
  }

  /// Validate drafts and committed values alike; zero is reserved for drafts.
  static void validateResource(CatalogResource resource) {
    _id(resource.id);
    _revision(resource.revision);
    _label(resource.name, ResourceCatalogLimits.name);
    switch (resource) {
      case Preset():
        PresetMapper.validateSource(resource.stSource);
        switch (checkPreset(resource)) {
          case PresetProblem.invalid:
            _fail(ResourceCatalogIssue.invalid);
          case PresetProblem.tooLarge:
            _fail(ResourceCatalogIssue.tooLarge);
          case null:
        }
      case Worldbook():
        switch (checkWorldbook(resource)) {
          case WorldbookProblem.invalid:
            _fail(ResourceCatalogIssue.invalid);
          case WorldbookProblem.tooLarge:
            _fail(ResourceCatalogIssue.tooLarge);
          case null:
        }
      case RegexRule():
        switch (checkRegexRule(resource)) {
          case RegexRuleProblem.invalid:
            _fail(ResourceCatalogIssue.invalid);
          case RegexRuleProblem.tooLarge:
            _fail(ResourceCatalogIssue.tooLarge);
          case null:
        }
        RegexRuleMapper.validateSource(resource.scriptSource);
      case QuickPhrase():
        _label(resource.actionName, ResourceCatalogLimits.name);
        _text(resource.text, ResourceCatalogLimits.phrase);
    }
  }

  static Map<String, Object> _base(CatalogResource r) => {
    'id': r.id,
    'name': r.name,
    'revision': r.revision,
  };
  static QuickPhrase _quickPhrase(Object? value) {
    final m = jsonObject(value, {
      'id',
      'name',
      'revision',
      'actionName',
      'text',
    });
    return QuickPhrase(
      id: jsonString(m, 'id'),
      name: jsonString(m, 'name'),
      revision: jsonInt(m, 'revision'),
      actionName: jsonString(m, 'actionName'),
      text: jsonString(m, 'text'),
    );
  }

  static void _id(String value) {
    if (!ResourceCatalogLimits.validId(value)) {
      _fail(ResourceCatalogIssue.invalid);
    }
  }

  static void _revision(int value) {
    if (value < 0 || value > ResourceCatalogLimits.revision) {
      _fail(ResourceCatalogIssue.invalid);
    }
  }

  static void _label(String value, int max) {
    if (!ResourceCatalogLimits.validStoredLabel(value)) {
      _fail(ResourceCatalogIssue.invalid);
    }
  }

  static void _text(String value, int max) {
    if (value.contains('\u0000') || value.trim().isEmpty) {
      _fail(ResourceCatalogIssue.invalid);
    }
  }

  static Never _fail(ResourceCatalogIssue issue) =>
      throw ResourceCatalogException(issue);
}
