// 定义角色卡格式、来源与领域数据，并提供开场白和本地头像映射。
enum CharacterCardFormat { builtIn, v1, v2, v3 }

enum TestCharacterSource { builtIn, imported, test }

class CharacterCard {
  const CharacterCard({
    required this.id,
    required this.name,
    required this.description,
    required this.tags,
    required this.openingMessage,
    this.format = CharacterCardFormat.builtIn,
    this.source = TestCharacterSource.builtIn,
    this.hasLorebook = false,
    this.portraitPath,
    this.personality = '',
    this.scenario = '',
  });

  final String id;
  final String name;
  final String description;
  final List<String> tags;
  final String openingMessage;
  final String personality;
  final String scenario;
  final CharacterCardFormat format;
  final TestCharacterSource source;
  final bool hasLorebook;

  /// Set by a local repository, never read from a card document.
  final String? portraitPath;

  String get openingForChat => openingMessage.replaceAll('{{char}}', name);

  CharacterCard withPortraitPath(String path) => CharacterCard(
    id: id,
    name: name,
    description: description,
    tags: tags,
    openingMessage: openingMessage,
    personality: personality,
    scenario: scenario,
    format: format,
    source: source,
    hasLorebook: hasLorebook,
    portraitPath: path,
  );

  CharacterCard withSource(TestCharacterSource value) => CharacterCard(
    id: id,
    name: name,
    description: description,
    tags: tags,
    openingMessage: openingMessage,
    personality: personality,
    scenario: scenario,
    format: format,
    source: value,
    hasLorebook: hasLorebook,
    portraitPath: portraitPath,
  );
}
