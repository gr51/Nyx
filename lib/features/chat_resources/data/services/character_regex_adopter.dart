// 将角色文档中的正则按来源位置收纳为资源，绝不修改全局默认或会话选择。
import 'dart:convert';

import 'package:nyx/features/library/domain/models/character_import_limits.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/regex_rule_options.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import '../../domain/services/character_regex.dart';
import 'import_json.dart';
import 'st_regex_importer.dart';

final class CharacterRegexAdopter {
  const CharacterRegexAdopter(this._catalog);
  final ResourceCatalogRepository _catalog;

  Future<bool> adopt({
    required String characterId,
    required String characterName,
    required List<int> cardDocument,
  }) async {
    if (cardDocument.length > maxCardDocumentBytes ||
        characterRegexRuleId(characterId, 0) == null) {
      return false;
    }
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
      final catalog = await _catalog.load();
      var complete = scripts.length <= maxCharacterRegexSourceEntries;
      final drafts = <RegexRule>[];
      for (
        var index = 0;
        index < scripts.length && index < maxCharacterRegexSourceEntries;
        index++
      ) {
        final id = characterRegexRuleId(characterId, index)!;
        if (catalog.regexRules.any((rule) => rule.id == id)) continue;
        if (catalog.regexRules.length + drafts.length >=
            ResourceCatalogLimits.resourcesPerKind) {
          complete = false;
          break;
        }
        try {
          final rule = importStRegexScripts(
            utf8.encode(jsonEncode([scripts[index]])),
            name: '$characterName 的正则 ${index + 1}',
            scriptType: RegexScriptType.scoped,
            newId: () => id,
          ).single;
          drafts.add(rule);
        } on ResourceImportException {
          complete = false;
        }
      }
      if (drafts.isEmpty) return complete;
      return await _append(drafts, catalog.revision) && complete;
    } on Exception {
      return false;
    }
  }

  Future<bool> _append(List<RegexRule> drafts, int expectedRevision) async {
    var pending = drafts;
    var revision = expectedRevision;
    var complete = true;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        await _catalog.append(pending, expectedRevision: revision);
        return complete;
      } on ResourceCatalogException catch (failure) {
        if (failure.issue == ResourceCatalogIssue.unsupported) {
          return await _createIndividually(pending) && complete;
        }
        if (failure.issue != ResourceCatalogIssue.conflict) return false;

        final current = await _catalog.load();
        final regexIds = current.regexRules.map((rule) => rule.id).toSet();
        final occupiedIds = {
          for (final kind in ResourceKind.values)
            for (final resource in current.resources(kind)) resource.id,
        };
        final retryDrafts = <RegexRule>[];
        for (final draft in pending) {
          if (regexIds.contains(draft.id)) continue;
          if (occupiedIds.contains(draft.id)) {
            complete = false;
            continue;
          }
          retryDrafts.add(draft);
        }
        pending = retryDrafts;
        if (pending.isEmpty) return complete;
        final capacity =
            ResourceCatalogLimits.resourcesPerKind - current.regexRules.length;
        if (pending.length > capacity) {
          pending = pending.take(capacity).toList();
          complete = false;
        }
        if (pending.isEmpty) return false;
        revision = current.revision;
      }
    }
    return false;
  }

  Future<bool> _createIndividually(List<RegexRule> drafts) async {
    var catalog = await _catalog.load();
    var complete = true;
    for (final draft in drafts) {
      if (catalog.regexRules.any((rule) => rule.id == draft.id)) continue;
      if (catalog.regexRules.length >= ResourceCatalogLimits.resourcesPerKind) {
        return false;
      }
      try {
        catalog = await _catalog.create(draft);
      } on ResourceCatalogException catch (failure) {
        if (failure.issue != ResourceCatalogIssue.conflict) return false;
        catalog = await _catalog.load();
        if (!catalog.regexRules.any((rule) => rule.id == draft.id)) {
          complete = false;
        }
      }
    }
    return complete;
  }
}
