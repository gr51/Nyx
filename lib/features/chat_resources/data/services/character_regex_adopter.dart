// 将角色文档中的正则按来源位置收纳为资源，绝不修改全局默认或会话选择。
import 'dart:convert';
import 'package:nyx/features/library/domain/models/character_import_limits.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/services/character_regex.dart';
import 'import_json.dart';
import 'st_regex_importer.dart';

final class CharacterRegexAdopter {
  const CharacterRegexAdopter(this._catalog);
  final ResourceCatalogRepository _catalog;

  Future<bool> adopt({required String characterId, required String characterName,
    required List<int> cardDocument}) async {
    if (cardDocument.length > maxCardDocumentBytes || characterRegexRuleId(characterId, 0) == null) return false;
    try {
      final root = importJsonObject(cardDocument);
      final data = root['data'];
      final fields = data is Map<String, dynamic> ? data : root;
      final extensions = fields['extensions'];
      if (extensions == null) return true;
      if (extensions is! Map<String, dynamic>) return false;
      final scripts = extensions['regex_scripts'];
      if (scripts == null) return true;
      if (scripts is! List) return false;
      if (scripts.isEmpty) return true;
      var catalog = await _catalog.load();
      var complete = scripts.length <= maxCharacterRegexSourceEntries;
      for (var index = 0; index < scripts.length && index < maxCharacterRegexSourceEntries; index++) {
        final id = characterRegexRuleId(characterId, index)!;
        if (catalog.regexRules.any((rule) => rule.id == id)) continue;
        if (catalog.regexRules.length >= ResourceCatalogLimits.resourcesPerKind) { complete = false; break; }
        try {
          final rule = importStRegexScripts(utf8.encode(jsonEncode([scripts[index]])),
            name: '$characterName 的正则 ${index + 1}',
            scriptType: RegexScriptType.scoped, newId: () => id).single;
          catalog = await _catalog.create(rule);
        } on ResourceImportException {
          complete = false;
        } on ResourceCatalogException catch (failure) {
          if (failure.issue != ResourceCatalogIssue.conflict) return false;
          catalog = await _catalog.load();
          if (!catalog.regexRules.any((rule) => rule.id == id)) complete = false;
        }
      }
      return complete;
    } on Exception {
      return false;
    }
  }
}
