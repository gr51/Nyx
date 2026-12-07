// 保存插件拥有的导入来源，宿主只绑定候选身份并传递不透明文档。
import 'dart:convert';

import '../../../../core/storage/strict_json.dart';
import 'chat_candidate_identity.dart';
import 'chat_session_failure.dart';

abstract final class ChatImportSource {
  static const key = '_nyx_import_source';
  static const maxBytes = 16 * 1024 * 1024;
  static const maxStreamBytes = 32 * 1024 * 1024;

  static Map<String, Object?>? read(Map<String, Object?> value) {
    final source = envelope(value);
    return source?['kind'] == 'plugin-import' ? source : null;
  }

  static Map<String, Object?>? envelope(Map<String, Object?> value) {
    final source = value[key];
    return source is Map<String, Object?> &&
            const {'plugin-import', 'public-data'}.contains(source['kind']) &&
            source['version'] == 1
        ? source
        : null;
  }

  /// 在公开输入边界保存恰好与内部结构同形的字段，往返时恢复原值。
  static Map<String, Object?> protectPublic(Map<String, Object?> value) {
    if (envelope(value) == null) return value;
    return {
      ...value,
      key: freeze({
        'kind': 'public-data',
        'version': 1,
        'publicJson': jsonEncode(value[key]),
      }),
    };
  }

  static Map<String, Object?> attach(
    Map<String, Object?> value, {
    required String pluginId,
    required Map<String, Object?> provenance,
    List<String> candidateIds = const [],
    required Map<String, Object?> baseline,
    String? name,
    String? createdAt,
  }) {
    final data = provenance['data'];
    final states = provenance['swipeInfoState'];
    if (pluginId.isEmpty ||
        pluginId.trim() != pluginId ||
        pluginId.length > 160 ||
        data is! String ||
        (states != null &&
            (states is! List || states.length != candidateIds.length))) {
      _invalid();
    }
    return {
      ...value,
      key: freeze({
        'kind': 'plugin-import',
        'version': 1,
        'pluginId': pluginId,
        'data': data,
        'baselineJson': jsonEncode(baseline),
        'candidateIds': candidateIds,
        'name': ?name,
        'createdAt': ?createdAt,
        if (value.containsKey(key)) 'publicJson': jsonEncode(value[key]),
        if (provenance.containsKey('extraState'))
          'extraState': provenance['extraState'],
        if (states is List)
          'swipeInfoState': {
            for (var index = 0; index < states.length; index++)
              candidateIds[index]: states[index],
          },
      }),
    };
  }

  static Map<String, Object?> publicData(Map<String, Object?> value) {
    final source = envelope(value);
    if (source == null) return {...value};
    return {
      for (final entry in value.entries)
        if (entry.key != key) entry.key: entry.value,
      if (source['publicJson'] case final String json) key: _json(json),
    };
  }

  static Map<String, Object?> preserve(
    Map<String, Object?> previous,
    Map<String, Object?> current, {
    String extraState = 'object',
    bool currentIsPublic = false,
  }) {
    final source = read(previous);
    final public = currentIsPublic ? current : publicData(current);
    if (source == null) return protectPublic(public);
    final preserved = {...source, 'extraState': extraState}
      ..remove('publicJson');
    if (public.containsKey(key)) {
      preserved['publicJson'] = jsonEncode(public[key]);
    }
    return {...public, key: freeze(preserved)};
  }

  static Map<String, Object?> freeze(Map<String, Object?> source) {
    if (source['kind'] == 'public-data') {
      if (source.length != 3 ||
          source['version'] != 1 ||
          source['publicJson'] is! String) {
        _invalid();
      }
      _checkSize(source);
      _json(source['publicJson']! as String);
      return Map<String, Object?>.unmodifiable(source);
    }
    const allowed = {
      'kind',
      'version',
      'pluginId',
      'data',
      'baselineJson',
      'candidateIds',
      'name',
      'createdAt',
      'publicJson',
      'extraState',
      'swipeInfoState',
    };
    final ids = source['candidateIds'];
    final states = source['swipeInfoState'];
    if (source.keys.any((key) => !allowed.contains(key)) ||
        source['kind'] != 'plugin-import' ||
        source['version'] != 1 ||
        source['pluginId'] is! String ||
        (source['pluginId']! as String).isEmpty ||
        (source['pluginId']! as String).trim() != source['pluginId'] ||
        (source['pluginId']! as String).length > 160 ||
        source['data'] is! String ||
        source['baselineJson'] is! String ||
        ids is! List ||
        ids.length > 128 ||
        ids.any((id) => id is! String) ||
        (source.containsKey('name') && source['name'] is! String) ||
        (source.containsKey('createdAt') && source['createdAt'] is! String) ||
        (source.containsKey('publicJson') && source['publicJson'] is! String) ||
        (source.containsKey('extraState') && !_state(source['extraState'])) ||
        (states != null &&
            (states is! Map<String, Object?> ||
                states.length > 256 ||
                states.values.any((state) => !_state(state))))) {
      _invalid();
    }
    _checkSize(source);
    if (_json(source['baselineJson']! as String) is! Map<String, Object?>) {
      _invalid();
    }
    if (source['publicJson'] case final String json) _json(json);
    final candidateIds = ChatCandidateIdentity.resolve(
      messageId: '',
      count: ids.length,
      ids: ids.cast<String>(),
    );
    if (states is Map<String, Object?>) {
      // 新候选的显式状态以新身份记录，原候选列表仍绑定导入时的槽位。
      ChatCandidateIdentity.resolve(
        messageId: '',
        count: states.length,
        ids: states.keys.toList(growable: false),
      );
    }
    return Map<String, Object?>.unmodifiable({
      ...source,
      'candidateIds': candidateIds,
      if (states is Map<String, Object?>)
        'swipeInfoState': Map<String, Object?>.unmodifiable(states),
    });
  }

  static void _checkSize(Map<String, Object?> source) {
    if (utf8.encode(jsonEncode(source)).length > maxBytes) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
  }

  static Object? _json(String source) {
    try {
      final value = decodeStrictJsonText(
        source,
        maxDepth: 28,
        maxNodes: 262144,
      );
      if (!_finite(value)) _invalid();
      return value;
    } on FormatException {
      _invalid();
    }
  }

  static bool _finite(Object? value) => switch (value) {
    Map<String, Object?> map => map.values.every(_finite),
    List<Object?> list => list.every(_finite),
    double number => number.isFinite,
    _ => true,
  };

  static bool _state(Object? value) =>
      const {'absent', 'null', 'object'}.contains(value);

  static Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
}
