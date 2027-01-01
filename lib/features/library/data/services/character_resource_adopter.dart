// 收编原生角色资源与格式插件已校验的兼容资源，不从兼容原文二次解析。
import 'package:nyx/features/chat_resources/data/services/resource_catalog_append.dart';
import 'package:nyx/features/chat_resources/domain/models/character_resource_adoption.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_metadata.dart';
import 'native_character_resources.dart';

final class CharacterResourceAdopter {
  const CharacterResourceAdopter(ResourceCatalogRepository catalog)
    : _catalog = catalog;

  final ResourceCatalogRepository? _catalog;

  Future<CharacterResourceAdoption> adopt(CharacterImportDraft draft) async {
    if (draft.card.format == CharacterCardFormat.nyxCard) {
      return _adoptNative(draft);
    }
    if (draft.formatResources case final attached?) {
      return _adoptFormatResources(draft, attached);
    }
    return (
      worldbookLost: draft.card.hasLorebook,
      regexLost: true,
    );
  }

  Future<CharacterResourceAdoption> _adoptFormatResources(
    CharacterImportDraft draft,
    CharacterImportResources attached,
  ) async {
    final issues = attached.issues;
    final resources = attached.resources;
    final catalog = _catalog;
    if (resources.isEmpty || catalog == null) {
      return (
        worldbookLost: issues.worldbookLost ||
            catalog == null && resources.any((resource) => resource is Worldbook),
        regexLost: issues.regexLost ||
            catalog == null && resources.any((resource) => resource is RegexRule),
      );
    }
    try {
      await appendMissingResourcesGuarded(
        catalog,
        resources,
        checkCurrent: _leaseGuard(draft),
      );
      return issues;
    } catch (_) {
      return _lostWith(issues, resources);
    }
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
    if (catalog == null) return _lostWith(decoded.issues, decoded.resources);
    final checkCurrent = _leaseGuard(draft);
    try {
      await appendMissingResourcesGuarded(
        catalog,
        decoded.resources,
        checkCurrent: checkCurrent,
      );
      return decoded.issues;
    } on ResourceCatalogException catch (failure) {
      if (failure.issue == ResourceCatalogIssue.conflict) {
        return _lostWith(decoded.issues, decoded.resources);
      }
      // 单个资源校验失败时，拆分收编正则与世界书，避免整批丢失。
      final regexes =
          decoded.resources.whereType<RegexRule>().toList(growable: false);
      final worldbooks =
          decoded.resources.whereType<Worldbook>().toList(growable: false);
      if (regexes.isEmpty || worldbooks.isEmpty) {
        return _lostWith(decoded.issues, decoded.resources);
      }
      final regexOk = await _appendSubset(catalog, regexes, checkCurrent);
      final wbOk = await _appendSubset(catalog, worldbooks, checkCurrent);
      return (
        worldbookLost: decoded.issues.worldbookLost || !wbOk,
        regexLost: decoded.issues.regexLost || !regexOk,
      );
    } catch (_) {
      return _lostWith(decoded.issues, decoded.resources);
    }
  }

  Future<bool> _appendSubset(
    ResourceCatalogRepository catalog,
    List<CatalogResource> items,
    void Function() checkCurrent,
  ) async {
    try {
      await appendMissingResourcesGuarded(
        catalog,
        items,
        checkCurrent: checkCurrent,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  void Function() _leaseGuard(CharacterImportDraft draft) => () {
    if (draft.importerIsCurrent?.call() == false) {
      throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
    }
  };

  CharacterResourceAdoption _lostWith(
    CharacterResourceAdoption issues,
    Iterable<CatalogResource> resources,
  ) => (
    worldbookLost: issues.worldbookLost ||
        resources.any((resource) => resource is Worldbook),
    regexLost: issues.regexLost ||
        resources.any((resource) => resource is RegexRule),
  );
}
