// 严格编码和解码有版本、大小及条数边界的记忆 JSON 文档。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/memory_entry.dart';
import '../../domain/models/memory_settings.dart';

abstract final class MemoryMapper {
  static const maxBytes = 2 * 1024 * 1024;
  static const maxEntries = 4096;

  static const _settingsNamespace = 'nyx.memory-settings';
  static const _entriesNamespace = 'nyx.session-memory';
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
  static const _entriesKeys = {
    'namespace',
    'version',
    'sessionId',
    'entries',
  };
  static const _entryKeys = {
    'id',
    'content',
    'createdAt',
    'enabled',
    'turnRange',
  };
  static const _turnRangeKeys = {'from', 'to'};

  static Uint8List encodeSettings(MemorySettings value) {
    _validateSettings(value);
    return _encode({
      'namespace': _settingsNamespace,
      'version': 1,
      'shortTermLimit': value.shortTermLimit,
      'longTermEnabled': value.longTermEnabled,
      'capacity': value.capacity,
      'injectionDepth': value.injectionDepth,
      'injectionRole': value.injectionRole.name,
      'summaryPrompt': value.summaryPrompt,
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
    );
    final roleName = _string(map['injectionRole']);
    final result = MemorySettings(
      shortTermLimit: _integer(map['shortTermLimit']),
      longTermEnabled: _boolean(map['longTermEnabled']),
      capacity: _integer(map['capacity']),
      injectionDepth: _integer(map['injectionDepth']),
      injectionRole: PromptRole.values.byName(roleName),
      summaryPrompt: _string(map['summaryPrompt']),
    );
    _validateSettings(result);
    return result;
  }

  static Uint8List encodeEntries(String sessionId, List<MemoryEntry> entries) {
    sessionFileName(sessionId);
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
    return _encode({
      'namespace': _entriesNamespace,
      'version': 1,
      'sessionId': sessionId,
      'entries': rows,
    });
  }

  static List<MemoryEntry> decodeEntries(Uint8List? bytes, String sessionId) {
    sessionFileName(sessionId);
    if (bytes == null) {
      return const [];
    }
    final map = _object(
      bytes,
      namespace: _entriesNamespace,
      keys: _entriesKeys,
    );
    if (map['sessionId'] != sessionId ||
        map['entries'] is! List ||
        (map['entries'] as List).length > maxEntries) {
      throw const FormatException('Invalid memory entries');
    }
    final ids = <String>{};
    final result = <MemoryEntry>[];
    for (final Object? row in map['entries'] as List) {
      if (row is! Map<String, dynamic> || !_sameKeys(row, _entryKeys)) {
        throw const FormatException('Invalid memory entry');
      }
      final id = _string(row['id']);
      final content = _string(row['content']);
      final createdAt = DateTime.tryParse(_string(row['createdAt']));
      final enabled = _boolean(row['enabled']);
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
        turnRange: turnRange,
      );
      if (!entry.isValid || !ids.add(id)) {
        throw const FormatException('Invalid memory entry');
      }
      result.add(entry);
    }
    return List.unmodifiable(result);
  }

  static String sessionFileName(String sessionId) {
    _id(sessionId);
    final encoded = base64Url
        .encode(utf8.encode(sessionId))
        .replaceAll('=', '');
    return 'nyx-session-memory-v1-$encoded.json';
  }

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
  }) {
    if (bytes.length > maxBytes) {
      throw const FormatException('Memory document too large');
    }
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic> ||
        !_sameKeys(value, keys) ||
        value['namespace'] != namespace ||
        value['version'] is! int ||
        value['version'] != 1) {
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

  static void _id(String id) {
    if (id.isEmpty ||
        id.length > 256 ||
        id != id.trim() ||
        id.contains(RegExp(r'[\\/\x00-\x1f\x7f]'))) {
      throw const FormatException('Invalid session id');
    }
  }
}
