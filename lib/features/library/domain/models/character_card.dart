// 定义角色卡格式、来源与领域数据，并提供开场白和本地头像映射。
import 'character_depth_prompt.dart';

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
    this.systemPrompt = '',
    this.postHistoryInstructions = '',
    this.messageExample = '',
    this.alternateGreetings = const [],
    this.depthPrompt,
    this.creatorNotes = '',
    this.creator = '',
    this.characterVersion = '',
  });

  final String id;
  final String name;
  final String description;
  final List<String> tags;
  final String openingMessage;
  final String personality;
  final String scenario;

  /// Replaces the default main instruction; `{{original}}` keeps the default.
  final String systemPrompt;

  /// Sent after the whole history, right before the model answers.
  final String postHistoryInstructions;

  /// Raw example dialogue; blocks are separated by `<START>`.
  final String messageExample;
  final List<String> alternateGreetings;
  final CharacterDepthPrompt? depthPrompt;

  /// For the reader of the card only; never sent to a model.
  final String creatorNotes;
  final String creator;
  final String characterVersion;
  final CharacterCardFormat format;
  final TestCharacterSource source;
  final bool hasLorebook;

  /// Set by a local repository, never read from a card document.
  final String? portraitPath;

  String get openingForChat => openingMessage.replaceAll('{{char}}', name);

  CharacterCard withPortraitPath(String path) => _copy(portraitPath: path);

  CharacterCard withSource(TestCharacterSource value) => _copy(source: value);

  /// A copy whose lists can no longer be changed through the original owner.
  CharacterCard frozen() => _copy(freeze: true);

  CharacterCard _copy({
    String? portraitPath,
    TestCharacterSource? source,
    bool freeze = false,
  }) => CharacterCard(
    id: id,
    name: name,
    description: description,
    tags: freeze ? List.unmodifiable(tags) : tags,
    openingMessage: openingMessage,
    personality: personality,
    scenario: scenario,
    systemPrompt: systemPrompt,
    postHistoryInstructions: postHistoryInstructions,
    messageExample: messageExample,
    alternateGreetings: freeze
        ? List.unmodifiable(alternateGreetings)
        : alternateGreetings,
    depthPrompt: depthPrompt,
    creatorNotes: creatorNotes,
    creator: creator,
    characterVersion: characterVersion,
    format: format,
    source: source ?? this.source,
    hasLorebook: hasLorebook,
    portraitPath: portraitPath ?? this.portraitPath,
  );
}
