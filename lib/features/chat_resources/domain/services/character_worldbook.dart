// 约定角色卡自带的世界书在资源目录中的身份，让角色与它的世界书无需另存绑定关系。
import '../models/resource_catalog_limits.dart';

/// The id of the worldbook that holds what the card of the character
/// [characterId] brought along. Null for a character whose id cannot be
/// part of a resource id, which then has no worldbook of its own.
String? characterWorldbookId(String characterId) {
  final id = 'lore-$characterId';
  return ResourceCatalogLimits.validId(id) ? id : null;
}
