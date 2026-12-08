// 严格编码和解码有版本、大小及条数边界的记忆 JSON 文档。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/memory_entry.dart';
import '../../domain/models/memory_settings.dart';
import '../../domain/models/memory_vector_settings.dart';
import '../../domain/repositories/memory_repository.dart';

abstract final class MemoryMapper {
  static const maxBytes = 2 * 1024 * 1024;
  static const maxEntries = 4096;
  static const settingsFileName = 'nyx-memory-settings-v1.json';
  static const _sessionFilePrefix = 'nyx-session-memory-v1-';
  static const _characterFilePrefix = 'nyx-character-memory-v1-';

  static const _settingsNamespace = 'nyx.memory-settings';
  static const _entriesNamespace = 'nyx.session-memory';
  static const _characterEntriesNamespace = 'nyx.character-memory';
  static const _settingsKeys = {
    'namespace',
    'version',
    'shortTermLimit',
    'longTermEnabled',
    'capacity',
    'injectionDepth',
    'injectionRole',
    'summaryPrompt',
  };
  static const _settingsV2Keys = {..._settingsKeys, 'vector'};
  static const _vectorKeys = {
    'enabled',
    'topK',
    'similarityPercent',
    'maxTokens',
  };
  static const _entriesKeys = {
    'namespace',
    'version',
    'sessionId',
    'entries',
  };
  static const _characterEntriesKeys = {
    'namespace',
    'version',
    'characterId',
    'entries',
  };
  static const _sessionV2Keys = {..._entriesKeys, 'injectionSettings'};
  static const _injectionKeys = {
    'longTermEnabled',
    'capacity',
    'injectionDepth',
    'injectionRole',
  };
  static const _entryKeys = {
    'id',
    'content',
    'createdAt',
    'enabled',
    'turnRange',
  };
  static const _pinnedEntryKeys = {..._entryKeys, 'pinned'};
  static const _turnRangeKeys = {'from', 'to'};

  static Uint8List encodeSettings(MemorySettings value) {
    _validateSettings(value);
    // 向量检索保持默认值时继续写 v1，旧版本仍可读取。
    final vector = value.vector;
    final hasVector = !vector.isDefault;
    return _encode({
      'namespace': _settingsNamespace,
      'version': hasVector ? 2 : 1,
      'shortTermLimit': value.shortTermLimit,
      'longTermEnabled': value.longTermEnabled,
      'capacity': value.capacity,
      'injectionDepth': value.injectionDepth,
      'injectionRole': value.injectionRole.name,
      'summaryPrompt': value.summaryPrompt,
      if (hasVector)
        'vector': {
          'enabled': vector.enabled,
          'topK': vector.topK,
          'similarityPercent': vector.similarityPercent,
          'maxTokens': vector.maxTokens,
        },
    });
  }

  static MemorySettings decodeSettings(Uint8List? bytes) {
    if (bytes == null) {
      return const MemorySettings();
    }
    final map = _object(
      bytes,
      namespace: _settingsNamespace,
      keys: _settingsKeys,
      version2Keys: _settingsV2Keys,
    );
    final roleName = _string(map['injectionRole']);
    final result = MemorySettings(
      shortTermLimit: _integer(map['shortTermLimit']),
      longTermEnabled: _boolean(map['longTermEnabled']),
      capacity: _integer(map['capacity']),
      injectionDepth: _integer(map['injectionDepth']),
      injectionRole: PromptRole.values.byName(roleName),
      summaryPrompt: _string(map['summaryPrompt']),
      vector: map['version'] == 2
          ? _decodeVectorSettings(map['vector'])
          : const MemoryVectorSettings(),
    );
    _validateSettings(result);
    return result;
  }

  static Uint8List encodeEntries(
    String sessionId,
    List<MemoryEntry> entries, {
    MemoryInjectionSettings? injectionSettings,
  }) {
    _validateSessionId(sessionId);
    if (injectionSettings != null && !injectionSettings.isValid) {
      throw const FormatException('Invalid memory injection settings');
    }
    final rows = _encodeEntryRows(entries);
    return _encode({
      'namespace': _entriesNamespace,
      'version': injectionSettings == null ? 1 : 2,
      'sessionId': sessionId,
      'entries': rows,
      if (injectionSettings != null)
        'injectionSettings': {
          'longTermEnabled': injectionSettings.longTermEnabled,
          'capacity': injectionSettings.capacity,
          'injectionDepth': injectionSettings.injectionDepth,
          'injectionRole': injectionSettings.injectionRole.name,
        },
    });
  }

  static Uint8List encodeCharacterEntries(
    String characterId,
    List<MemoryEntry> entries,
  ) {
    _validateCharacterId(characterId);
    final rows = _encodeEntryRows(entries);
    return _encode({
      'namespace': _characterEntriesNamespace,
      'version': 1,
      'characterId': characterId,
      'entries': rows,
    });
  }

  static List<MemoryEntry> decodeEntries(Uint8List? bytes, String sessionId) =>
      decodeSession(bytes, sessionId).entries;

  static SessionMemory decodeSession(Uint8List? bytes, String sessionId) {
    _validateSessionId(sessionId);
    if (bytes == null) {
      return (entries: const <MemoryEntry>[], injectionSettings: null);
    }
    final map = _object(
      bytes,
      namespace: _entriesNamespace,
      keys: _entriesKeys,
      version2Keys: _sessionV2Keys,
    );
    final rows = map['entries'];
    if (map['sessionId'] != sessionId ||
        rows is! List ||
        rows.length > maxEntries) {
      throw const FormatException('Invalid memory entries');
    }
    final injectionSettings = map['version'] == 2
        ? _decodeInjectionSettings(map['injectionSettings'])
        : null;
    return (
      entries: _decodeEntryRows(rows),
      injectionSettings: injectionSettings,
    );
  }

  static List<MemoryEntry> decodeCharacterEntries(
    Uint8List? bytes,
    String characterId,
  ) {
    _validateCharacterId(characterId);
    if (bytes == null) {
      return const <MemoryEntry>[];
    }
    final map = _object(
      bytes,
      namespace: _characterEntriesNamespace,
      keys: _characterEntriesKeys,
    );
    final rows = map['entries'];
    if (map['characterId'] != characterId ||
        rows is! List ||
        rows.length > maxEntries) {
      throw const FormatException('Invalid character memory entries');
    }
    return _decodeEntryRows(rows);
  }

  static List<Map<String, Object?>> _encodeEntryRows(
    List<MemoryEntry> entries,
  ) {
    _validateEntries(entries);
    var estimatedBytes = 64;
    final rows = <Map<String, Object?>>[];
    for (final entry in entries) {
      final row = _entryRow(entry);
      final encoded = utf8.encode(jsonEncode(row));
      estimatedBytes += encoded.length + 1;
      if (estimatedBytes > maxBytes) {
        throw const FormatException('Memory entries document too large');
      }
      rows.add(row);
    }
    return rows;
  }

  static List<MemoryEntry> _decodeEntryRows(List<dynamic> rows) {
    final ids = <String>{};
    final result = <MemoryEntry>[];
    for (final Object? row in rows) {
      // 未固定的条目不写 pinned，旧文档按未固定读取。
      if (row is! Map<String, dynamic> ||
          !(_sameKeys(row, _entryKeys) || _sameKeys(row, _pinnedEntryKeys)) ||
          row['pinned'] == false) {
        throw const FormatException('Invalid memory entry');
      }
      final id = _string(row['id']);
      final content = _string(row['content']);
      final createdAt = DateTime.tryParse(_string(row['createdAt']));
      final enabled = _boolean(row['enabled']);
      final pinned = row.containsKey('pinned') && _boolean(row['pinned']);
      final rawRange = row['turnRange'];
      ({String from, String to})? turnRange;
      if (rawRange != null) {
        if (rawRange is! Map<String, dynamic> ||
            !_sameKeys(rawRange, _turnRangeKeys)) {
          throw const FormatException('Invalid turn range');
        }
        turnRange = (
          from: _string(rawRange['from']),
          to: _string(rawRange['to']),
        );
      }
      final entry = MemoryEntry(
        id: id,
        content: content,
        createdAt:
            createdAt ?? (throw const FormatException('Invalid entry date')),
        enabled: enabled,
        pinned: pinned,
        turnRange: turnRange,
      );
      if (!entry.isValid || !ids.add(id)) {
        throw const FormatException('Invalid memory entry');
      }
      result.add(entry);
    }
    return List<MemoryEntry>.unmodifiable(result);
  }

  static MemoryVectorSettings _decodeVectorSettings(Object? value) {
    if (value is! Map<String, dynamic> || !_sameKeys(value, _vectorKeys)) {
      throw const FormatException('Invalid memory vector settings');
    }
    return MemoryVectorSettings(
      enabled: _boolean(value['enabled']),
      topK: _integer(value['topK']),
      similarityPercent: _integer(value['similarityPercent']),
      maxTokens: _integer(value['maxTokens']),
    );
  }

  static MemoryInjectionSettings _decodeInjectionSettings(Object? value) {
    if (value is! Map<String, dynamic> || !_sameKeys(value, _injectionKeys)) {
      throw const FormatException('Invalid memory injection settings');
    }
    final settings = MemoryInjectionSettings(
      longTermEnabled: _boolean(value['longTermEnabled']),
      capacity: _integer(value['capacity']),
      injectionDepth: _integer(value['injectionDepth']),
      injectionRole: PromptRole.values.byName(_string(value['injectionRole'])),
    );
    if (!settings.isValid) {
      throw const FormatException('Invalid memory injection settings');
    }
    return settings;
  }

  static String sessionFileName(String sessionId) {
    _validateSessionId(sessionId);
    // 保持已发布的文件名；升级只改文档内的 version。
    return '$_sessionFilePrefix$sessionId.json';
  }

  static String? sessionIdFromFileName(String name) {
    if (!name.startsWith(_sessionFilePrefix) || !name.endsWith('.json')) {
      return null;
    }
    final id = name.substring(_sessionFilePrefix.length, name.length - 5);
    return isValidMemorySessionId(id) ? id : null;
  }

  static String characterFileName(String characterId) {
    _validateCharacterId(characterId);
    return '$_characterFilePrefix$characterId.json';
  }

  static String? characterIdFromFileName(String name) {
    if (!name.startsWith(_characterFilePrefix) || !name.endsWith('.json')) {
      return null;
    }
    final id = name.substring(_characterFilePrefix.length, name.length - 5);
    return isValidMemoryCharacterId(id) ? id : null;
  }

  static bool isMemorySidecarFileName(String name) =>
      sessionIdFromFileName(name) != null ||
      characterIdFromFileName(name) != null;

  static void _validateSettings(MemorySettings value) {
    if (!value.isValid) {
      throw const FormatException('Invalid memory settings');
    }
  }

  static void _validateEntries(List<MemoryEntry> entries) {
    if (entries.length > maxEntries) {
      throw const FormatException('Too many memory entries');
    }
    final ids = <String>{};
    for (final entry in entries) {
      if (!entry.isValid || !ids.add(entry.id)) {
        throw const FormatException('Invalid memory entry');
      }
    }
  }

  static Map<String, Object?> _entryRow(MemoryEntry entry) => {
    'id': entry.id,
    'content': entry.content,
    'createdAt': entry.createdAt.toUtc().toIso8601String(),
    'enabled': entry.enabled,
    if (entry.pinned) 'pinned': true,
    'turnRange': entry.turnRange == null
        ? null
        : {'from': entry.turnRange!.from, 'to': entry.turnRange!.to},
  };

  static Uint8List _encode(Object value) {
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(value)));
    if (bytes.length > maxBytes) {
      throw const FormatException('Memory document too large');
    }
    return bytes;
  }

  static Map<String, dynamic> _object(
    Uint8List bytes, {
    required String namespace,
    required Set<String> keys,
    Set<String>? version2Keys,
  }) {
    if (bytes.length > maxBytes) {
      throw const FormatException('Memory document too large');
    }
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic> || value['namespace'] != namespace) {
      throw const FormatException('Invalid memory document');
    }
    final version = value['version'];
    final expectedKeys = version is! int
        ? null
        : switch (version) {
            1 => keys,
            2 => version2Keys,
            _ => null,
          };
    if (expectedKeys == null || !_sameKeys(value, expectedKeys)) {
      throw const FormatException('Invalid memory document');
    }
    return value;
  }

  static bool _sameKeys(Map<dynamic, dynamic> value, Set<String> keys) {
    if (value.length != keys.length) {
      return false;
    }
    return value.keys.every((Object? key) => key is String && keys.contains(key));
  }

  static String _string(Object? value) =>
      value is String ? value : throw const FormatException('Expected string');

  static int _integer(Object? value) =>
      value is int ? value : throw const FormatException('Expected integer');

  static bool _boolean(Object? value) =>
      value is bool ? value : throw const FormatException('Expected boolean');

  static void _validateSessionId(String id) {
    if (!isValidMemorySessionId(id)) {
      throw const FormatException('Invalid session id');
    }
  }

  static void _validateCharacterId(String id) {
    if (!isValidMemoryCharacterId(id)) {
      throw const FormatException('Invalid character id');
    }
  }
}
