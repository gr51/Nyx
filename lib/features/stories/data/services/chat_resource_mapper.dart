// 严格编解码会话资源选择与回合修订引用，不接受资源正文或未知字段。
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

import 'package:nyx/features/chat_resources/domain/services/chat_resource_compiler.dart';

import '../../domain/models/chat_resource_pin.dart';
import '../../domain/models/chat_resource_selection.dart';

abstract final class ChatResourceMapper {
  static Map<String, Object?> selection(ChatResourceSelection value) => {
    'presetMode': value.presetMode.name,
    'presetId': value.presetId,
    'characterWorldbook': value.characterWorldbookId,
    'worldbooks': value.worldbookIds,
    'regex': value.regexRuleIds,
    'quickPhrases': value.quickPhraseIds,
  };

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
      phraseKey,
    });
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
      quickPhraseIds: _ids(map[phraseKey]),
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

  static List<String> _ids(Object? value) {
    if (value is! List || value.length > 32) _invalid();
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
