// 校验 NyxCard 原生附带资源，按最终角色身份绑定世界书与正则的稳定来源位置。
import 'dart:typed_data';

import 'package:nyx/features/library/data/services/nyxcard_document_codec.dart';

import '../../domain/models/character_resource_adoption.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/services/character_regex.dart';
import '../../domain/services/character_worldbook.dart';
import 'regex_rule_mapper.dart';
import 'resource_catalog_mapper.dart';
import 'resource_catalog_work.dart';
import 'worldbook_mapper.dart';

typedef NativeCharacterResources = ({
  List<CatalogResource> resources,
  CharacterResourceAdoption issues,
});

Future<NativeCharacterResources> readNativeCharacterResources(
  Uint8List document,
  String characterId,
) => runResourceCatalogWork(
  document.length,
  () => _decode(document, characterId),
);

NativeCharacterResources _decode(Uint8List bytes, String characterId) {
  final decoded = decodeNyxCardDocument(bytes);
  if (decoded is! NyxCardDocumentSuccess) throw const FormatException();
  final value = decoded.document['resources'];
  if (value == null) {
    return (
      resources: const [],
      issues: (worldbookLost: false, regexLost: false),
    );
  }
  if (value is! Map<String, Object?> ||
      value['version'] is! int ||
      value['version'] != 1 ||
      value.keys.any(
        (key) => !{'version', 'worldbook', 'regexRules'}.contains(key),
      )) {
    throw const FormatException();
  }
  final resources = <CatalogResource>[];
  var worldbookLost = false;
  var regexLost = false;
  final rawBook = value['worldbook'];
  if (rawBook != null) {
    try {
      final id = characterWorldbookId(characterId);
      if (id == null || rawBook is! Map<String, Object?>) {
        throw const FormatException();
      }
      final book = WorldbookMapper.decode({
        ...rawBook,
        'id': id,
        'revision': 0,
      });
      ResourceCatalogMapper.validateResource(book);
      resources.add(book);
    } catch (_) {
      worldbookLost = true;
    }
  }
  final rawRules = value['regexRules'];
  if (rawRules != null) {
    if (rawRules is! List || rawRules.length > maxCharacterRegexSourceEntries) {
      regexLost = true;
    } else {
      for (var index = 0; index < rawRules.length; index++) {
        try {
          final raw = rawRules[index];
          final id = characterRegexRuleId(characterId, index);
          if (raw is! Map<String, Object?> || id == null) {
            throw const FormatException();
          }
          final rule = RegexRuleMapper.decode({
            ...raw,
            'id': id,
            'revision': 0,
          });
          ResourceCatalogMapper.validateResource(rule);
          resources.add(rule);
        } catch (_) {
          regexLost = true;
        }
      }
    }
  }
  return (
    resources: List.unmodifiable(resources),
    issues: (worldbookLost: worldbookLost, regexLost: regexLost),
  );
}
