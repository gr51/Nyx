// 严格映射有界本地目录 JSON，拒绝未知字段、重复键和不支持的版本。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/services/safe_chat_pattern.dart';

abstract final class ResourceCatalogMapper {
  static const maxBytes = 4 * 1024 * 1024;
  static const version = 2;

  static ResourceCatalogSnapshot decode(List<int> bytes) {
    if (bytes.length > maxBytes) _fail(ResourceCatalogIssue.tooLarge);
    try {
      final source = utf8.decode(bytes);
      _JsonShapeCheck(source).check();
      final root = jsonDecode(source);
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
      final map = _object(root, {
        'version',
        'revision',
        'defaultPresetId',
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
        revision: _int(map, 'revision'),
        defaultPresetId: defaultId as String?,
        presets: _list(map, 'presets').map(_preset).toList(),
        worldbooks: _list(map, 'worldbooks').map(_worldbook).toList(),
        regexRules: _list(map, 'regexRules').map(_regex).toList(),
        quickPhrases: _list(map, phraseKey).map(_quickPhrase).toList(),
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
        'presets': [
          for (final p in snapshot.presets)
            {..._base(p), 'systemPrompt': p.systemPrompt},
        ],
        'worldbooks': [
          for (final b in snapshot.worldbooks)
            {
              ..._base(b),
              'entries': [
                for (final e in b.entries)
                  {
                    'id': e.id,
                    'keys': e.keys,
                    'content': e.content,
                    'constant': e.constant,
                    'enabled': e.enabled,
                  },
              ],
            },
        ],
        'regexRules': [
          for (final r in snapshot.regexRules)
            {
              ..._base(r),
              'pattern': r.pattern,
              'replacement': r.replacement,
              'enabled': r.enabled,
              'order': r.order,
            },
        ],
        'quickPhrases': [
          for (final p in snapshot.quickPhrases)
            {..._base(p), 'actionName': p.actionName, 'text': p.text},
        ],
      }),
    );
    if (bytes.length > maxBytes) _fail(ResourceCatalogIssue.tooLarge);
    return Uint8List.fromList(bytes);
  }

  static void validate(ResourceCatalogSnapshot snapshot) {
    _revision(snapshot.revision);
    final ids = <String>{};
    for (final kind in ResourceKind.values) {
      final values = snapshot.resources(kind);
      if (values.length > ResourceCatalogLimits.resourcesPerKind) {
        _fail(ResourceCatalogIssue.tooLarge);
      }
      for (final resource in values) {
        validateResource(resource);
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
  }

  /// Validate drafts and committed values alike; zero is reserved for drafts.
  static void validateResource(CatalogResource resource) {
    _id(resource.id);
    _revision(resource.revision);
    _label(resource.name, ResourceCatalogLimits.name);
    switch (resource) {
      case Preset():
        _text(resource.systemPrompt, ResourceCatalogLimits.systemPrompt);
      case Worldbook():
        if (resource.entries.length > ResourceCatalogLimits.entries) {
          _fail(ResourceCatalogIssue.tooLarge);
        }
        final ids = <String>{};
        for (final entry in resource.entries) {
          _id(entry.id);
          if (!ids.add(entry.id)) _fail(ResourceCatalogIssue.invalid);
          _text(entry.content, ResourceCatalogLimits.content);
          if (entry.keys.length > ResourceCatalogLimits.keys) {
            _fail(ResourceCatalogIssue.tooLarge);
          }
          if ((!entry.constant && entry.keys.isEmpty) ||
              entry.keys.toSet().length != entry.keys.length) {
            _fail(ResourceCatalogIssue.invalid);
          }
          for (final key in entry.keys) {
            _label(key, ResourceCatalogLimits.keyLength);
          }
        }
      case RegexRule():
        if (resource.order < 0 ||
            resource.order > ResourceCatalogLimits.order) {
          _fail(ResourceCatalogIssue.invalid);
        }
        _text(resource.pattern, ResourceCatalogLimits.pattern);
        _text(
          resource.replacement,
          ResourceCatalogLimits.replacement,
          empty: true,
        );
        try {
          SafeChatPattern.compile(resource.pattern);
        } on FormatException {
          _fail(ResourceCatalogIssue.invalid);
        }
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
  static Preset _preset(Object? value) {
    final m = _object(value, {'id', 'name', 'revision', 'systemPrompt'});
    return Preset(
      id: _string(m, 'id'),
      name: _string(m, 'name'),
      revision: _int(m, 'revision'),
      systemPrompt: _string(m, 'systemPrompt'),
    );
  }

  static Worldbook _worldbook(Object? value) {
    final m = _object(value, {'id', 'name', 'revision', 'entries'});
    return Worldbook(
      id: _string(m, 'id'),
      name: _string(m, 'name'),
      revision: _int(m, 'revision'),
      entries: _list(
        m,
        'entries',
        max: ResourceCatalogLimits.entries,
      ).map(_entry).toList(),
    );
  }

  static WorldbookEntry _entry(Object? value) {
    final m = _object(value, {'id', 'keys', 'content', 'constant', 'enabled'});
    final keys = _list(m, 'keys', max: ResourceCatalogLimits.keys);
    if (keys.any((k) => k is! String)) throw const FormatException();
    return WorldbookEntry(
      id: _string(m, 'id'),
      keys: keys.cast<String>(),
      content: _string(m, 'content'),
      constant: _bool(m, 'constant'),
      enabled: _bool(m, 'enabled'),
    );
  }

  static RegexRule _regex(Object? value) {
    final m = _object(value, {
      'id',
      'name',
      'revision',
      'pattern',
      'replacement',
      'enabled',
      'order',
    });
    return RegexRule(
      id: _string(m, 'id'),
      name: _string(m, 'name'),
      revision: _int(m, 'revision'),
      pattern: _string(m, 'pattern'),
      replacement: _string(m, 'replacement'),
      enabled: _bool(m, 'enabled'),
      order: _int(m, 'order'),
    );
  }

  static QuickPhrase _quickPhrase(Object? value) {
    final m = _object(value, {'id', 'name', 'revision', 'actionName', 'text'});
    return QuickPhrase(
      id: _string(m, 'id'),
      name: _string(m, 'name'),
      revision: _int(m, 'revision'),
      actionName: _string(m, 'actionName'),
      text: _string(m, 'text'),
    );
  }

  static Map<String, dynamic> _object(Object? value, Set<String> keys) {
    if (value is! Map<String, dynamic> ||
        value.length != keys.length ||
        !value.keys.every(keys.contains)) {
      throw const FormatException();
    }
    return value;
  }

  static List<dynamic> _list(
    Map<String, dynamic> m,
    String k, {
    int max = ResourceCatalogLimits.resourcesPerKind,
  }) {
    final v = m[k];
    if (v is! List) throw const FormatException();
    if (v.length > max) _fail(ResourceCatalogIssue.tooLarge);
    return v;
  }

  static String _string(Map<String, dynamic> m, String k) {
    final v = m[k];
    if (v is! String) throw const FormatException();
    return v;
  }

  static int _int(Map<String, dynamic> m, String k) {
    final v = m[k];
    if (v is! int) throw const FormatException();
    return v;
  }

  static bool _bool(Map<String, dynamic> m, String k) {
    final v = m[k];
    if (v is! bool) throw const FormatException();
    return v;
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
    if (!ResourceCatalogLimits.validLabel(value, max)) {
      _fail(ResourceCatalogIssue.invalid);
    }
  }

  static void _text(String value, int max, {bool empty = false}) {
    if (value.length > max) _fail(ResourceCatalogIssue.tooLarge);
    if (value.contains('\u0000') || (!empty && value.trim().isEmpty)) {
      _fail(ResourceCatalogIssue.invalid);
    }
  }

  static Never _fail(ResourceCatalogIssue issue) =>
      throw ResourceCatalogException(issue);
}

/// A bounded structural pass catches duplicate object keys before jsonDecode
/// could silently discard them. jsonDecode still owns full JSON syntax checks.
final class _JsonShapeCheck {
  _JsonShapeCheck(this.source);
  final String source;
  int offset = 0;
  void check() {
    _value(0);
    _space();
    if (offset != source.length) throw const FormatException();
  }

  void _space() {
    while (offset < source.length &&
        [9, 10, 13, 32].contains(source.codeUnitAt(offset))) {
      offset++;
    }
  }

  bool _take(String token) {
    _space();
    if (source.startsWith(token, offset)) {
      offset += token.length;
      return true;
    }
    return false;
  }

  void _need(String token) {
    if (!_take(token)) throw const FormatException();
  }

  String _string() {
    _space();
    final start = offset;
    _need('"');
    while (offset < source.length) {
      final character = source.codeUnitAt(offset++);
      if (character == 92) {
        offset++;
      } else if (character == 34) {
        return jsonDecode(source.substring(start, offset)) as String;
      }
    }
    throw const FormatException();
  }

  void _value(int depth) {
    if (depth > 8) throw const FormatException();
    _space();
    if (_take('{')) {
      final keys = <String>{};
      if (_take('}')) return;
      do {
        if (!keys.add(_string())) throw const FormatException();
        _need(':');
        _value(depth + 1);
      } while (_take(','));
      _need('}');
    } else if (_take('[')) {
      if (_take(']')) return;
      do {
        _value(depth + 1);
      } while (_take(','));
      _need(']');
    } else if (offset < source.length && source.codeUnitAt(offset) == 34) {
      _string();
    } else {
      final start = offset;
      while (offset < source.length &&
          ![9, 10, 13, 32, 44, 93, 125].contains(source.codeUnitAt(offset))) {
        offset++;
      }
      if (offset == start) throw const FormatException();
      jsonDecode(source.substring(start, offset));
    }
  }
}
