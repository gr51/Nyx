// 复用角色公开导出投影，合并完整文档并保留本机私有字段与角色变量身份。
import 'dart:convert';
import 'dart:typed_data';

import '../../../stories/domain/models/variable_address.dart';
import '../../../stories/domain/models/variable_values.dart';
import '../../../stories/domain/services/variable_write_port.dart';
import '../../domain/models/character_card.dart';
import '../../domain/repositories/character_repository.dart';
import 'character_card_decoder.dart';
import 'character_card_encoder.dart';
import 'character_document_fields.dart';
import 'character_variable_document.dart';

/// 公开投影与 JSON 导出使用同一过滤器；不在兼容入口引入另一份私有键清单。
Uint8List projectCharacterPublicDocument(
  Uint8List source, {
  required String characterId,
}) {
  final card = decodeCharacterDocument(source, id: characterId);
  if (card.format == CharacterCardFormat.nyxCard) {
    // 原生配置沿既有公开导出过滤，保留 card.native。
    final document = _json(
      encodeNyxCharacterCardExport(card, sourceDocument: source).bytes,
    );
    for (final fields in [document, document['card'] as Map<String, dynamic>]) {
      for (final key in const [
        'secret',
        'internal_path',
        'internalPath',
        'apiKey',
        'api_key',
        'authorization',
        'accessToken',
        'access_token',
        'refreshToken',
        'refresh_token',
      ]) {
        fields.remove(key);
      }
    }
    return Uint8List.fromList(utf8.encode(jsonEncode(document)));
  }
  _requirePublicCard(card);
  return encodeCharacterCardExport(card, sourceDocument: source).bytes;
}

/// 对同一公开投影做完整 JSON 比较，忽略编码空白和对象键顺序。
bool sameCharacterPublicDocument(Uint8List expected, Uint8List current) =>
    _sameJson(_json(expected), _json(current));

/// 新稿先经过公开过滤；当前源中被过滤的值只从本机恢复，不接受调用方覆盖。
/// 其余字段按完整替换处理，删除、扩展、世界书和未知字段均进入同一次 CAS。
Uint8List replaceCharacterPublicDocument(
  Uint8List source,
  Uint8List document, {
  required String characterId,
  required Uint8List currentPublicDocument,
}) {
  final before = decodeCharacterDocument(source, id: characterId);
  final after = decodeCharacterDocument(document, id: characterId);
  _requirePublicCard(before);
  if ((after.format == CharacterCardFormat.nyxCard) !=
      (before.format == CharacterCardFormat.nyxCard)) {
    throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
  }
  final publicNext = projectCharacterPublicDocument(
    document,
    characterId: characterId,
  );
  final current = _json(source);
  final published = _json(currentPublicDocument);
  final next = _json(publicNext);
  _restorePrivateValues(current, published, next);

  // 同一变量所有者的公开表变化必须同步修订与回执，否则旧回执的摘要会失效。
  final previousVariables = _variables(current);
  final nextVariables = _variables(next);
  if (previousVariables.valid != nextVariables.valid ||
      _jsonIdentity(previousVariables.value) !=
          _jsonIdentity(nextVariables.value)) {
    if (!nextVariables.valid || nextVariables.value is! Map<String, dynamic>) {
      throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
    }
    final owner = CharacterVariableDocument.decode(source, characterId);
    final values = VariableValues(nextVariables.value as Map<String, dynamic>);
    final operation = VariableWriteOperation.issue(
      expectedRevision: owner.revision,
      address: VariableAddress.character(characterId),
      values: values,
    ).bindToOwner(owner.revision);
    final updatedOwner = _json(owner.append(operation));
    final metadata =
        _fields(updatedOwner)['extensions'] as Map<String, dynamic>;
    final extensions = _extensions(_fields(next));
    extensions[CharacterVariableDocument.metadataKey] =
        metadata[CharacterVariableDocument.metadataKey];
    _fields(next)['extensions'] = extensions;
  }

  final bytes = Uint8List.fromList(utf8.encode(jsonEncode(next)));
  // 私有值恢复后再次经同一 decoder 核对，返回实体始终由最终存储字节生成。
  _requirePublicCard(decodeCharacterDocument(bytes, id: characterId));
  return bytes;
}

void _requirePublicCard(CharacterCard card) {
  if (card.format != CharacterCardFormat.nyxCard &&
      card.format != CharacterCardFormat.v1 &&
      card.format != CharacterCardFormat.v2 &&
      card.format != CharacterCardFormat.v3) {
    throw const CharacterSaveException(CharacterSaveIssue.readOnly);
  }
}

Map<String, dynamic> _json(Uint8List bytes) {
  final root = jsonDecode(utf8.decode(bytes));
  if (root is! Map<String, dynamic>) {
    throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
  }
  return root;
}

Map<String, dynamic> _fields(Map<String, dynamic> document) =>
    characterDocumentFields(document);

Map<String, dynamic> _extensions(Map<String, dynamic> fields) {
  final raw = fields['extensions'];
  if (raw == null) return <String, dynamic>{};
  if (raw is! Map<String, dynamic>) {
    throw const CharacterSaveException(CharacterSaveIssue.invalidDraft);
  }
  return raw;
}

/// 与变量文档解码器保持相同的 Tavern Helper 设置与旧变量槽位选择规则。
/// 不改动表时不额外限制旧卡的变量树；变更时由现有 VariableValues 校验。
({bool valid, Object? value}) _variables(Map<String, dynamic> document) {
  final rawExtensions = _fields(document)['extensions'];
  if (rawExtensions != null && rawExtensions is! Map<String, dynamic>) {
    return (valid: false, value: rawExtensions);
  }
  final extensions = rawExtensions as Map<String, dynamic>? ?? const {};
  Object? raw;
  if (!extensions.containsKey('tavern_helper')) {
    raw = extensions['TavernHelper_characterScriptVariables'];
  } else {
    final settings = extensions['tavern_helper'];
    if (settings == null) {
      raw = null;
    } else if (settings is Map<String, dynamic>) {
      raw = settings['variables'];
    } else if (settings is List) {
      final normalized = <String, Object?>{};
      for (final pair in settings) {
        if (pair is! List ||
            pair.length != 2 ||
            pair.first is! String ||
            normalized.containsKey(pair.first)) {
          return (valid: false, value: settings);
        }
        normalized[pair.first as String] = pair.last;
      }
      raw = normalized['variables'];
    } else {
      return (valid: false, value: settings);
    }
  }
  if (raw == null) return (valid: true, value: <String, dynamic>{});
  return (valid: raw is Map<String, dynamic>, value: raw);
}

/// 导出过滤只删除字段或把本地资源定位值置空，不改变列表长度。
/// 依据实际投影差异恢复精确槽位，避免对未知作者字段做猜测。
void _restorePrivateValues(
  Map<String, dynamic> source,
  Map<String, dynamic> publicSource,
  Map<String, dynamic> next,
) {
  for (final entry in source.entries) {
    final key = entry.key;
    if (!publicSource.containsKey(key)) {
      next[key] = entry.value;
      continue;
    }
    final before = publicSource[key];
    if (_sameJson(entry.value, before)) continue;
    final after = next[key];
    if (entry.value is Map<String, dynamic> && before is Map<String, dynamic>) {
      final nested = after is Map<String, dynamic>
          ? after
          : <String, dynamic>{};
      _restorePrivateValues(
        entry.value as Map<String, dynamic>,
        before,
        nested,
      );
      if (nested.isNotEmpty || after is Map<String, dynamic>) {
        next[key] = nested;
      }
    } else if (entry.value is List && before is List) {
      if (after is! List) continue;
      _restorePrivateList(entry.value as List, before, after);
    } else {
      next[key] = entry.value;
    }
  }
}

void _restorePrivateList(List source, List publicSource, List next) {
  // 唯一的作者 id 允许编辑同项正文；其余项按完整公开身份匹配，避免重排错配。
  // 重复公开项按出现次序配对，同一源项的私有值不会分配给多个新项。
  final matches = <String, List<int>>{};
  final sourceIds = _uniqueListIds(publicSource);
  final nextIds = _uniqueListIds(next);
  for (var index = 0; index < publicSource.length; index++) {
    matches
        .putIfAbsent(_jsonIdentity(publicSource[index]), () => [])
        .add(index);
  }
  final used = <int>{};
  final offsets = <String, int>{};
  for (var position = 0; position < next.length; position++) {
    final item = next[position];
    if (item is! Map<String, dynamic> && item is! List) continue;
    final id = _listItemId(item);
    var index = id != null && nextIds[id] == position ? sourceIds[id] : null;
    if (index == null || used.contains(index)) {
      final key = _jsonIdentity(item);
      final indices = matches[key];
      var offset = offsets[key] ?? 0;
      while (indices != null &&
          offset < indices.length &&
          used.contains(indices[offset])) {
        offset++;
      }
      if (indices == null || offset >= indices.length) continue;
      index = indices[offset];
      offsets[key] = offset + 1;
    }
    used.add(index);
    if (item is Map<String, dynamic> &&
        source[index] is Map<String, dynamic> &&
        publicSource[index] is Map<String, dynamic>) {
      _restorePrivateValues(
        source[index] as Map<String, dynamic>,
        publicSource[index] as Map<String, dynamic>,
        item,
      );
    } else if (item is List &&
        source[index] is List &&
        publicSource[index] is List) {
      _restorePrivateList(
        source[index] as List,
        publicSource[index] as List,
        item,
      );
    }
  }
}

Map<String, int> _uniqueListIds(List items) {
  final indices = <String, int>{};
  final duplicates = <String>{};
  for (var index = 0; index < items.length; index++) {
    final id = _listItemId(items[index]);
    if (id == null || duplicates.contains(id)) continue;
    if (indices.containsKey(id)) {
      indices.remove(id);
      duplicates.add(id);
    } else {
      indices[id] = index;
    }
  }
  return indices;
}

String? _listItemId(Object? item) {
  final id = item is Map<String, dynamic> ? item['id'] : null;
  return id is int || (id is String && id.isNotEmpty) ? jsonEncode(id) : null;
}

String _jsonIdentity(Object? value) => jsonEncode(_canonicalJson(value));

Object? _canonicalJson(Object? value) {
  if (value is Map<String, dynamic>) {
    final keys = value.keys.toList()..sort();
    return {for (final key in keys) key: _canonicalJson(value[key])};
  }
  if (value is List) return value.map(_canonicalJson).toList(growable: false);
  return value;
}

bool _sameJson(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((key) => b.containsKey(key) && _sameJson(a[key], b[key]));
  }
  if (a is List && b is List) {
    return a.length == b.length &&
        a.indexed.every((entry) => _sameJson(entry.$2, b[entry.$1]));
  }
  if (a is num && b is num) return a.toString() == b.toString();
  return a == b;
}
