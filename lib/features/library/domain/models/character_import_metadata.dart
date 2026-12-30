// 保存格式插件已解析的角色附带资源与可选原生升级素材。
import 'package:nyx/features/chat_resources/domain/models/character_resource_adoption.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

typedef CharacterImportResources = ({
  List<CatalogResource> resources,
  CharacterResourceAdoption issues,
});

final class CharacterImportSuggestions {
  CharacterImportSuggestions({
    Iterable<String> statusHudSources = const [],
    Iterable<String> ruleSources = const [],
    this.worldbookEntryCount = 0,
    this.regexSourceCount = 0,
  }) : statusHudSources = List.unmodifiable(statusHudSources),
       ruleSources = List.unmodifiable(ruleSources);

  final List<String> statusHudSources;
  final List<String> ruleSources;
  final int worldbookEntryCount;
  final int regexSourceCount;
}
