// 严格映射有版本和大小上限的人设库文档，拒绝未知字段与越界内容；头像引用为可选字段。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/persona.dart';
import '../../domain/models/persona_library.dart';
import '../../domain/models/persona_limits.dart';
import '../../domain/repositories/persona_repository.dart';

abstract final class PersonaLibraryMapper {
  static const version = 2;
  static const maxBytes = 4 * 1024 * 1024;

  static const _rootKeys = {
    'version',
    'revision',
    'defaultPersonaId',
    'personas',
  };
  static const _personaKeys = {
    'id',
    'name',
    'description',
    'placement',
    'depth',
    'role',
  };

  /// Written only when set, so libraries without avatars keep their old bytes
  /// and documents from before avatars existed still decode.
  static const _optionalPersonaKeys = {
    'avatarId',
    'title',
    'lorebook',
    'connections',
  };

  /// Throws [PersonaIssue.invalid] or [PersonaIssue.tooLarge] for a library
  /// that must not be stored.
  static Uint8List encode(PersonaLibrary library) {
    validate(library);
    final hasExtended = library.personas.any(
      (persona) =>
          persona.title.isNotEmpty ||
          persona.lorebook != null ||
          persona.connections.isNotEmpty,
    );
    final bytes = utf8.encode(
      jsonEncode(<String, Object?>{
        'version': hasExtended ? version : 1,
        'revision': library.revision,
        'defaultPersonaId': library.defaultPersonaId,
        'personas': [
          for (final persona in library.personas)
            <String, Object?>{
              'id': persona.id,
              'name': persona.name,
              'description': persona.description,
              'placement': persona.placement.name,
              'depth': persona.depth,
              'role': persona.role.name,
              if (persona.avatarId != null) 'avatarId': persona.avatarId,
              if (persona.title.isNotEmpty) 'title': persona.title,
              if (persona.lorebook != null) 'lorebook': persona.lorebook,
              if (persona.connections.isNotEmpty)
                'connections': persona.connections,
            },
        ],
      }),
    );
    if (bytes.length > maxBytes) _fail(PersonaIssue.tooLarge);
    return bytes;
  }

  static PersonaLibrary decode(List<int> bytes) {
    if (bytes.length > maxBytes) _fail(PersonaIssue.tooLarge);
    final Object? document;
    try {
      document = decodeStrictJson(bytes, maxBytes: maxBytes);
    } on FormatException {
      _fail(PersonaIssue.corrupt);
    }
    if (document is! Map<String, Object?>) _fail(PersonaIssue.corrupt);
    final found = document['version'];
    if (found is! int || found < 1) _fail(PersonaIssue.corrupt);
    // A newer app wrote this; it must be left exactly as it is.
    if (found > version) _fail(PersonaIssue.unsupported);
    final root = _object(document, _rootKeys);
    final revision = root['revision'];
    final defaultId = root['defaultPersonaId'];
    final entries = root['personas'];
    if (revision is! int ||
        revision < 0 ||
        revision > PersonaLimits.revision ||
        defaultId is! String? ||
        entries is! List) {
      _fail(PersonaIssue.corrupt);
    }
    final library = PersonaLibrary(
      revision: revision,
      defaultPersonaId: defaultId,
      personas: [for (final entry in entries) _persona(entry)],
    );
    try {
      validate(library);
    } on PersonaException {
      _fail(PersonaIssue.corrupt);
    }
    return library;
  }

  static void validate(PersonaLibrary library) {
    if (library.personas.length > PersonaLimits.personas) {
      _fail(PersonaIssue.tooLarge);
    }
    final ids = <String>{};
    for (final persona in library.personas) {
      if (persona.name.length > PersonaLimits.name ||
          persona.description.length > PersonaLimits.description) {
        _fail(PersonaIssue.tooLarge);
      }
      if (!PersonaLimits.valid(persona) || !ids.add(persona.id)) {
        _fail(PersonaIssue.invalid);
      }
    }
    final defaultId = library.defaultPersonaId;
    if (library.revision < 0 ||
        library.revision > PersonaLimits.revision ||
        (defaultId != null && !ids.contains(defaultId))) {
      _fail(PersonaIssue.invalid);
    }
  }

  static Persona _persona(Object? value) {
    final fields = _object(value, _personaKeys, optional: _optionalPersonaKeys);
    final id = fields['id'];
    final name = fields['name'];
    final description = fields['description'];
    final depth = fields['depth'];
    final avatarId = fields['avatarId'];
    final title = fields['title'];
    final lorebook = fields['lorebook'];
    final rawConnections = fields['connections'];
    if (id is! String ||
        name is! String ||
        description is! String ||
        depth is! int ||
        (fields.containsKey('avatarId') && avatarId is! String) ||
        (fields.containsKey('title') && title is! String) ||
        (fields.containsKey('lorebook') && lorebook is! String) ||
        (fields.containsKey('connections') && rawConnections is! List)) {
      _fail(PersonaIssue.corrupt);
    }
    final connections = <Map<String, String>>[];
    if (rawConnections is List) {
      for (final item in rawConnections) {
        if (item is! Map<String, Object?> ||
            item.length != 2 ||
            item['type'] is! String ||
            item['id'] is! String) {
          _fail(PersonaIssue.corrupt);
        }
        connections.add(
          Map.unmodifiable({
            'type': item['type'] as String,
            'id': item['id'] as String,
          }),
        );
      }
    }
    return Persona(
      id: id,
      name: name,
      description: description,
      placement: _enum(PersonaPlacement.values, fields['placement']),
      depth: depth,
      role: _enum(PromptRole.values, fields['role']),
      avatarId: avatarId as String?,
      title: title as String? ?? '',
      lorebook: lorebook as String?,
      connections: List.unmodifiable(connections),
    );
  }

  static Map<String, Object?> _object(
    Object? value,
    Set<String> keys, {
    Set<String> optional = const {},
  }) {
    if (value is! Map<String, Object?> ||
        !keys.every(value.containsKey) ||
        value.keys.any((key) => !keys.contains(key) && !optional.contains(key))) {
      _fail(PersonaIssue.corrupt);
    }
    return value;
  }

  static T _enum<T extends Enum>(List<T> values, Object? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    _fail(PersonaIssue.corrupt);
  }

  static Never _fail(PersonaIssue issue) => throw PersonaException(issue);
}
