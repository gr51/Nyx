// 定义角色卡格式、来源与领域数据，并提供本地头像映射与冻结副本。
import 'character_depth_prompt.dart';
import 'character_expression.dart';

enum CharacterCardFormat { builtIn, v1, v2, v3, nyxCard }

enum TestCharacterSource { builtIn, imported, test }

class CharacterCard {
  static const nativeRuntimeProtocol = 'nyxNative';
  static const externalCardProtocol = 'externalCardCompatibility';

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
    this.hasEmbeddedScripts = false,
    this.runtimeProtocol = nativeRuntimeProtocol,
    this.declaredRuntimeProtocol,
    this.expressionSprites = const {},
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
  /// 导入时检测到的脚本元数据；不包含可执行内容。
  final bool hasEmbeddedScripts;

  /// 显式脚本协议路由；HTML/脚本存在本身不隐式授予原生卡第三方协议。
  final String runtimeProtocol;
  final String? declaredRuntimeProtocol;

  String get runtimeProtocolId => declaredRuntimeProtocol ?? runtimeProtocol;

  static bool isValidRuntimeProtocol(String value) =>
      value.length <= 128 && _runtimeProtocolPattern.stringMatch(value) == value;

  static final _runtimeProtocolPattern = RegExp(r'^[A-Za-z][A-Za-z0-9_.-]*$');

  /// 表情名到托管素材逻辑路径的映射；键为规范化后的 SillyTavern 标签。
  /// 图片字节仍在离线素材侧车里，不进入卡片正文。
  final CharacterExpressionSprites expressionSprites;

  static final _localIdentity = RegExp(r'^(?:import-[0-9a-f]{64}|[0-9a-f]{32})$');

  /// Restored session snapshots do not persist source; local IDs still require
  /// library admission when creating a new conversation, never when reopening.
  bool get isLibraryManaged => source == TestCharacterSource.imported ||
      _localIdentity.stringMatch(id) == id;

  /// Set by a local repository, never read from a card document.
  final String? portraitPath;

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
    hasEmbeddedScripts: hasEmbeddedScripts,
    runtimeProtocol: runtimeProtocol,
    declaredRuntimeProtocol: declaredRuntimeProtocol,
    portraitPath: portraitPath ?? this.portraitPath,
    expressionSprites: freeze
        ? Map.unmodifiable(expressionSprites)
        : expressionSprites,
  );
}
