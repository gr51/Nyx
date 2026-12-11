// 收编已校验的原生附带资源，旧格式仅保留既有迁移入口。
import 'package:nyx/features/library/data/services/character_card_decoder.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';

import '../../domain/models/character_resource_adoption.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import 'character_regex_adopter.dart';
import 'character_worldbook_adopter.dart';
import 'native_character_resources.dart';

typedef AdoptCharacterResource = Future<bool> Function({
  required String characterId,
  required String characterName,
  required List<int> cardDocument,
});

final class CharacterResourceAdopter {
  CharacterResourceAdopter(ResourceCatalogRepository catalog)
    : _catalog = catalog,
      worldbook = CharacterWorldbookAdopter(catalog).adopt,
      regex = CharacterRegexAdopter(catalog).adopt;

  const CharacterResourceAdopter.withAdopters({
    required this.worldbook,
    required this.regex,
  }) : _catalog = null;

  final ResourceCatalogRepository? _catalog;
  final AdoptCharacterResource worldbook;
  final AdoptCharacterResource regex;

  Future<CharacterResourceAdoption> adopt(CharacterImportDraft draft) async {
    if (draft.card.format == CharacterCardFormat.nyxCard) {
      return _adoptNative(draft);
    }
    // 以原始文档再次约束入口，避免模型格式与信封不一致时误收编扩展。
    if (!_isLegacyCardDocument(draft)) {
      return (worldbookLost: draft.card.hasLorebook, regexLost: true);
    }
    var worldbookLost = false;
    if (draft.card.hasLorebook) {
      worldbookLost = !await _attempt(worldbook, draft);
    }
    final regexLost = !await _attempt(regex, draft);
    return (worldbookLost: worldbookLost, regexLost: regexLost);
  }

  Future<CharacterResourceAdoption> _adoptNative(
    CharacterImportDraft draft,
  ) async {
    NativeCharacterResources decoded;
    try {
      decoded = await readNativeCharacterResources(
        draft.sourceDocument,
        draft.card.id,
      );
    } catch (_) {
      return (worldbookLost: draft.card.hasLorebook, regexLost: true);
    }
    final catalog = _catalog;
    if (decoded.resources.isEmpty) return decoded.issues;
    if (catalog == null) return _lost(decoded);
    void checkCurrent() {
      if (draft.importerIsCurrent?.call() == false) {
        throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
      }
    }

    try {
      for (var attempt = 0; attempt < 3; attempt++) {
        checkCurrent();
        final current = await catalog.load();
        checkCurrent();
        final existing = {
          for (final kind in ResourceKind.values)
            for (final resource in current.resources(kind))
              resource.id: resource.kind,
        };
        final missing = <CatalogResource>[];
        for (final resource in decoded.resources) {
          if (!existing.containsKey(resource.id)) {
            missing.add(resource);
          } else if (existing[resource.id] != resource.kind) {
            return _lost(decoded);
          }
        }
        if (missing.isEmpty) return decoded.issues;
        try {
          await catalog.appendGuarded(
            missing,
            expectedRevision: current.revision,
            checkCurrent: checkCurrent,
          );
          return decoded.issues;
        } on ResourceCatalogException catch (failure) {
          if (failure.issue == ResourceCatalogIssue.conflict) continue;
          // 单个资源（如超大世界书）校验失败时，拆分收编正则与世界书，避免正则整批丢失。
          final regexes = missing.whereType<RegexRule>().toList(growable: false);
          final worldbooks = missing.whereType<Worldbook>().toList(growable: false);
          if (regexes.isEmpty || worldbooks.isEmpty) rethrow;
          final regexOk = await _appendSubset(catalog, regexes, checkCurrent);
          final wbOk = await _appendSubset(catalog, worldbooks, checkCurrent);
          return (
            worldbookLost: decoded.issues.worldbookLost || !wbOk,
            regexLost: decoded.issues.regexLost || !regexOk,
          );
        }
      }
    } catch (_) {
      return _lost(decoded);
    }
    return _lost(decoded);
  }

  Future<bool> _appendSubset(
    ResourceCatalogRepository catalog,
    List<CatalogResource> items,
    void Function() checkCurrent,
  ) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        checkCurrent();
        final current = await catalog.load();
        checkCurrent();
        final existing = {
          for (final kind in ResourceKind.values)
            for (final resource in current.resources(kind))
              resource.id: resource.kind,
        };
        final missing = <CatalogResource>[];
        for (final item in items) {
          if (!existing.containsKey(item.id)) {
            missing.add(item);
          } else if (existing[item.id] != item.kind) {
            return false;
          }
        }
        if (missing.isEmpty) return true;
        await catalog.appendGuarded(
          missing,
          expectedRevision: current.revision,
          checkCurrent: checkCurrent,
        );
        return true;
      } on ResourceCatalogException catch (failure) {
        if (failure.issue != ResourceCatalogIssue.conflict) return false;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  CharacterResourceAdoption _lost(NativeCharacterResources decoded) => (
    worldbookLost:
        decoded.issues.worldbookLost ||
        decoded.resources.any((r) => r is Worldbook),
    regexLost:
        decoded.issues.regexLost ||
        decoded.resources.any((r) => r is RegexRule),
  );

  Future<bool> _attempt(
    AdoptCharacterResource adopter,
    CharacterImportDraft draft,
  ) async {
    try {
      return await adopter(
        characterId: draft.card.id,
        characterName: draft.card.name,
        cardDocument: draft.sourceDocument,
      );
    } catch (_) {
      return false;
    }
  }
}

bool _isLegacyCardDocument(CharacterImportDraft draft) {
  try {
    final card = decodeCharacterDocument(
      draft.sourceDocument,
      id: draft.card.id,
    );
    return card.format != CharacterCardFormat.nyxCard &&
        card.format == draft.card.format;
  } on CharacterImportException {
    return false;
  }
}
