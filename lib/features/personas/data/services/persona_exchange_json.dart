// 有界解析 Nyx、Tavern 与梨园人设交换文档，显式提示省略的绑定和头像；导出不含本机头像引用。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import '../../domain/models/persona.dart';
import '../../domain/models/persona_library.dart';
import '../../domain/models/persona_limits.dart';
import '../../domain/repositories/persona_exchange_repository.dart';
import 'persona_library_mapper.dart';

abstract final class PersonaExchangeJson {
  static const maxBytes = PersonaLibraryMapper.maxBytes;
  static Uint8List encode(List<Persona> personas) {
    if (personas.isEmpty) _invalid();
    final root = jsonDecode(utf8.decode(PersonaLibraryMapper.encode(PersonaLibrary(personas: personas)))) as Map<String, dynamic>;
    root.remove('revision'); root.remove('defaultPersonaId'); root['spec'] = 'nyx_personas';
    // 头像文件留在本机，交换文件不携带悬空引用。
    for (final persona in root['personas'] as List) { (persona as Map).remove('avatarId'); }
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(root)));
    if (bytes.length > maxBytes) _invalid();
    return bytes;
  }

  static PersonaImportPreview decode(List<int> bytes) {
    if (bytes.length > maxBytes) _invalid();
    _boundDepth(bytes);
    try {
      final root = decodeStrictJson(bytes, maxBytes: maxBytes);
      if (root is! Map<String, dynamic>) _invalid();
      if (root['spec'] == 'nyx_personas') {
        if (root.length != 3 || !root.keys.toSet().containsAll({'spec', 'version', 'personas'})) _invalid();
        final library = PersonaLibraryMapper.decode(utf8.encode(jsonEncode({
          'version': root['version'], 'revision': 0, 'defaultPersonaId': null, 'personas': root['personas'],
        })));
        return _preview(library.personas);
      }
      if (root.containsKey('spec')) _invalid();
      if (root.containsKey('version') && root['personas'] is List) {
        return _preview(PersonaLibraryMapper.decode(bytes).personas);
      }
      final names = root['personas'], descriptions = root['persona_descriptions'];
      if (names is Map<String, dynamic> && descriptions is Map<String, dynamic>) {
        if (descriptions.keys.any((key) => !names.containsKey(key))) _invalid();
        final personas = <Persona>[];
        var legacy = false;
        for (final entry in names.entries) {
          if (entry.key.isEmpty) _invalid();
          final value = descriptions[entry.key];
          final Map<String, dynamic> data = switch (value) {
            null => {}, String() => {'description': value}, Map<String, dynamic>() => value,
            _ => _invalid(),
          };
          final position = data['position'] ?? 0;
          if (position is! int) _invalid();
          final placement = switch (position) {
            0 || 1 => PersonaPlacement.inPrompt, 4 => PersonaPlacement.atDepth,
            9 => PersonaPlacement.none, _ => _invalid(),
          };
          legacy |= position == 1;
          final role = data['role'] ?? 0;
          if (role is! int || role < 0 || role >= PromptRole.values.length) _invalid();
          personas.add(_persona(entry.value, data['description'] ?? '', placement,
            data['depth'] ?? Persona.defaultDepth, PromptRole.values[role]));
        }
        return _preview(personas, notice: legacy
          ? '头像和默认设置不会导入；旧版的发送位置改为“随角色设定”。'
          : '头像和默认设置不会导入。');
      }
      if (names is List && root.containsKey('current') && root['byCard'] is Map) {
        final ids = <String>{};
        final personas = <Persona>[];
        for (final value in names) {
          if (value is! Map<String, dynamic> || value['id'] is! String ||
              (value['id'] as String).isEmpty || !ids.add(value['id'] as String)) {
            _invalid();
          }
          personas.add(_persona(value['name'], value['persona'], PersonaPlacement.inPrompt, Persona.defaultDepth, PromptRole.system));
        }
        return _preview(personas, notice: '头像和默认设置不会导入，发送位置统一为“随角色设定”。');
      }
      _invalid();
    } on PersonaExchangeException { rethrow; }
      on Exception { _invalid(); }
  }

  static Persona _persona(Object? name, Object? description, PersonaPlacement placement, Object? depth, PromptRole role) {
    if (name is! String || description is! String || depth is! int) _invalid();
    final value = Persona(id: newOpaqueId(), name: name, description: description, placement: placement, depth: depth, role: role);
    if (!PersonaLimits.valid(value)) _invalid();
    return value;
  }
  static PersonaImportPreview _preview(List<Persona> personas, {String? notice}) {
    if (personas.isEmpty || personas.length > PersonaLimits.personas) _invalid();
    return PersonaImportPreview(personas, notice: notice);
  }
  static void _boundDepth(List<int> bytes) {
    var depth = 0;
    var quoted = false, escaped = false;
    for (final byte in bytes) {
      if (quoted) {
        if (escaped) { escaped = false; }
        else if (byte == 92) { escaped = true; }
        else if (byte == 34) { quoted = false; }
      } else if (byte == 34) { quoted = true; }
      else if (byte == 123 || byte == 91) { if (++depth > 16) _invalid(); }
      else if (byte == 125 || byte == 93) { depth--; }
    }
  }
  static Never _invalid() => throw const PersonaExchangeException('人设文件无效、超出限制或包含不支持的位置。');
}
