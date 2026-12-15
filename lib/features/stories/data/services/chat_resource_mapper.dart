// 严格编解码会话资源引用、私有正文覆盖与回合修订，完整复用目录资源映射。
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/preset_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/worldbook_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/regex_rule_mapper.dart';

import '../../domain/services/chat_resource_compiler.dart';

import '../../domain/models/chat_resource_pin.dart';
import '../../domain/models/chat_resource_selection.dart';

abstract final class ChatResourceMapper {
  static Map<String, Object?> selection(ChatResourceSelection value) => {
    'presetMode': value.presetMode.name,
    'presetId': value.presetId,
    'characterWorldbook': value.characterWorldbookId,
    'worldbooks': value.worldbookIds,
    'regex': value.regexRuleIds,
    if (!value.followPresetRegex) 'followPresetRegex': false,
    'quickPhrases': value.quickPhraseIds,
    if (value.bodyOverrides != null)
      'bodyOverrides': _bodies(value.bodyOverrides!),
    if (value.hiddenResourceIds.isNotEmpty)
      'hiddenResourceIds': value.hiddenResourceIds,
  };

  static Map<String, Object?> _bodies(ResourceCatalogSnapshot value) {
    ResourceCatalogMapper.validate(value);
    if (value.defaultPresetId != null || value.quickPhrases.isNotEmpty) {
      _invalid();
    }
    return {
      'revision': value.revision,
      'presets': [for (final item in value.presets) PresetMapper.encode(item)],
      'worldbooks': [
        for (final item in value.worldbooks) WorldbookMapper.encode(item),
      ],
      'regexRules': [
        for (final item in value.regexRules) RegexRuleMapper.encode(item),
      ],
    };
  }

  static ResourceCatalogSnapshot _readBodies(Object? value) {
    final map = _object(value, {
      'revision',
      'presets',
      'worldbooks',
      'regexRules',
    });
    final revision = map['revision'];
    if (revision is! int) _invalid();
    List<Object?> items(String key) {
      final list = map[key];
      if (list is! List || list.length > 128) _invalid();
      return list;
    }

    final snapshot = ResourceCatalogSnapshot(
      revision: revision,
      presets: items('presets').map(PresetMapper.decode).toList(),
      worldbooks: items('worldbooks').map(WorldbookMapper.decode).toList(),
      regexRules: items('regexRules').map(RegexRuleMapper.decode).toList(),
    );
    ResourceCatalogMapper.validate(snapshot);
    return snapshot;
  }

  static ChatResourceSelection readSelection(
    Object? value, {
    bool legacyPhrases = false,
    bool characterWorldbook = true,
  }) {
    final phraseKey = legacyPhrases ? 'plugins' : 'quickPhrases';
    final map = _object(value, {
      'presetMode',
      'presetId',
      if (characterWorldbook) 'characterWorldbook',
      'worldbooks',
      'regex',
      if (value is Map && value.containsKey('followPresetRegex'))
        'followPresetRegex',
      phraseKey,
      if (value is Map && value.containsKey('bodyOverrides')) 'bodyOverrides',
      if (value is Map && value.containsKey('hiddenResourceIds'))
        'hiddenResourceIds',
    });
    if (map.containsKey('followPresetRegex') &&
        map['followPresetRegex'] is! bool) {
      _invalid();
    }
    final mode = _enum(ChatPresetMode.values, map['presetMode']);
    final preset = map['presetId'];
    if (preset != null && preset is! String) _invalid();
    final own = map['characterWorldbook'];
    if (own != null && own is! String) _invalid();
    return ChatResourceSelection(
      presetMode: mode,
      presetId: preset as String?,
      characterWorldbookId: own as String?,
      worldbookIds: _ids(map['worldbooks']),
      regexRuleIds: _ids(map['regex']),
      followPresetRegex: map.containsKey('followPresetRegex')
          ? map['followPresetRegex'] == true
          : true,
      quickPhraseIds: _ids(map[phraseKey]),
      bodyOverrides: map.containsKey('bodyOverrides')
          ? _readBodies(map['bodyOverrides'])
          : null,
      hiddenResourceIds: map.containsKey('hiddenResourceIds')
          ? _ids(map['hiddenResourceIds'], max: 384)
          : const [],
    );
  }

  static List<Map<String, Object?>>? pins(List<ChatResourcePin>? value) =>
      value == null
      ? null
      : [
          for (final pin in value)
            {'kind': pin.kind.name, 'id': pin.id, 'revision': pin.revision},
        ];

  static List<ChatResourcePin>? readPins(Object? value) {
    if (value == null) return null;
    if (value is! List || value.length > ChatResourceCompiler.maxPins) {
      _invalid();
    }
    final result = <ChatResourcePin>[];
    final seen = <String>{};
    for (final raw in value) {
      final map = _object(raw, const {'kind', 'id', 'revision'});
      final kind = _enum(ResourceKind.values, map['kind']);
      final id = map['id'];
      final revision = map['revision'];
      if (kind == ResourceKind.quickPhrase ||
          id is! String ||
          !ChatResourceSelection.validId(id) ||
          revision is! int ||
          revision < 1 ||
          revision > 0x1fffffffffffff ||
          !seen.add('${kind.name}:$id')) {
        _invalid();
      }
      result.add(ChatResourcePin(kind: kind, id: id, revision: revision));
    }
    if (result.where((pin) => pin.kind == ResourceKind.preset).length > 1) {
      _invalid();
    }
    return List.unmodifiable(result);
  }

  static List<String> _ids(Object? value, {int max = 32}) {
    if (value is! List || value.length > max) _invalid();
    final result = <String>[];
    for (final id in value) {
      if (id is! String ||
          !ChatResourceSelection.validId(id) ||
          result.contains(id)) {
        _invalid();
      }
      result.add(id);
    }
    return result;
  }

  static Map<String, Object?> _object(Object? value, Set<String> keys) {
    if (value is! Map<String, Object?> ||
        value.length != keys.length ||
        !keys.every(value.containsKey)) {
      _invalid();
    }
    return value;
  }

  static T _enum<T extends Enum>(List<T> values, Object? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return _invalid();
  }

  static Never _invalid() =>
      throw const FormatException('Invalid session resources');
}
