// 定义不含平台依赖的共享聊天资源及某一修订的不可变目录快照。
import 'package:nyx/domain/models/sampling_parameters.dart';

import 'preset_prompt.dart';
import 'preset_prompt_order.dart';
import 'preset_source_archive.dart';
import 'regex_rule_options.dart';
import 'regex_script_source.dart';
import 'worldbook_entry.dart';
import 'worldbook_compatibility.dart';

enum ResourceKind { preset, worldbook, regex, quickPhrase }

/// IDs are opaque: changing a name never changes identity, and a new item with
/// the same name does not inherit any session bindings.
sealed class CatalogResource {
  const CatalogResource({
    required this.id,
    required this.name,
    this.revision = 0,
  });
  final String id;
  final String name;
  final int revision;
  ResourceKind get kind;
  CatalogResource withRevision(int revision);
}

/// How a request is laid out and sampled: an ordered list of prompts, the
/// headings that frame examples and history, and the sampling parameters.
final class Preset extends CatalogResource {
  Preset({
    required super.id,
    required super.name,
    required List<PresetPrompt> prompts,
    List<PresetPromptOrder> promptOrders = const [],
    this.defaultPromptOrderId,
    this.selectedPromptOrderId,
    List<PresetPrompt>? requestPrompts,
    this.sampling = const SamplingParameters(),
    this.contextTokens,
    this.newChatPrompt = '',
    this.newExampleChatPrompt = '',
    this.squashSystemMessages = false,
    this.sourceArchive,
    super.revision,
  }) : prompts = List.unmodifiable(prompts),
       promptOrders = List.unmodifiable(promptOrders),
       requestPrompts = requestPrompts == null
           ? null
           : List.unmodifiable(requestPrompts);

  /// Shared definitions. Without promptOrders this is also the request order.
  final List<PresetPrompt> prompts;
  final List<PresetPromptOrder> promptOrders;
  final String? defaultPromptOrderId;

  /// Editor choice. Requests resolve an exact owner then the default order.
  final String? selectedPromptOrderId;

  /// Detached request layout. Mappers and editors always use [prompts].
  final List<PresetPrompt>? requestPrompts;
  final SamplingParameters sampling;

  /// Optional total context window for requests made with this preset.
  final int? contextTokens;

  /// Sent as a system message right before the history; empty sends none.
  final String newChatPrompt;

  /// Heads every block of example dialogue; empty adds no heading.
  final String newExampleChatPrompt;

  /// Joins neighbouring system prompts into one message.
  final bool squashSystemMessages;

  /// Original imported source archive and stable bindings; null for native/legacy presets.
  final PresetSourceArchive? sourceArchive;

  @override
  ResourceKind get kind => ResourceKind.preset;

  @override
  Preset withRevision(int revision) => copyWith(revision: revision);

  Preset copyWith({
    String? name,
    List<PresetPrompt>? prompts,
    List<PresetPromptOrder>? promptOrders,
    String? Function()? defaultPromptOrderId,
    String? Function()? selectedPromptOrderId,
    List<PresetPrompt>? requestPrompts,
    SamplingParameters? sampling,
    int? Function()? contextTokens,
    String? newChatPrompt,
    String? newExampleChatPrompt,
    bool? squashSystemMessages,
    PresetSourceArchive? sourceArchive,
    int? revision,
  }) => Preset(
    id: id,
    name: name ?? this.name,
    prompts: prompts ?? this.prompts,
    promptOrders: promptOrders ?? this.promptOrders,
    defaultPromptOrderId: defaultPromptOrderId == null
        ? this.defaultPromptOrderId
        : defaultPromptOrderId(),
    selectedPromptOrderId: selectedPromptOrderId == null
        ? this.selectedPromptOrderId
        : selectedPromptOrderId(),
    requestPrompts:
        requestPrompts ??
        (prompts == null && promptOrders == null && defaultPromptOrderId == null
            ? this.requestPrompts
            : null),
    sampling: sampling ?? this.sampling,
    contextTokens: contextTokens == null ? this.contextTokens : contextTokens(),
    newChatPrompt: newChatPrompt ?? this.newChatPrompt,
    newExampleChatPrompt: newExampleChatPrompt ?? this.newExampleChatPrompt,
    squashSystemMessages: squashSystemMessages ?? this.squashSystemMessages,
    sourceArchive: sourceArchive ?? this.sourceArchive,
    revision: revision ?? this.revision,
  );

  @override
  bool operator ==(Object other) {
    if (other is! Preset ||
        other.id != id ||
        other.name != name ||
        other.revision != revision ||
        other.sampling != sampling ||
        other.contextTokens != contextTokens ||
        other.newChatPrompt != newChatPrompt ||
        other.newExampleChatPrompt != newExampleChatPrompt ||
        other.squashSystemMessages != squashSystemMessages ||
        other.sourceArchive != sourceArchive ||
        other.defaultPromptOrderId != defaultPromptOrderId ||
        other.selectedPromptOrderId != selectedPromptOrderId ||
        other.promptOrders.length != promptOrders.length ||
        other.prompts.length != prompts.length) {
      return false;
    }
    for (var index = 0; index < promptOrders.length; index++) {
      if (other.promptOrders[index] != promptOrders[index]) return false;
    }
    for (var index = 0; index < prompts.length; index++) {
      if (other.prompts[index] != prompts[index]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    revision,
    sampling,
    contextTokens,
    newChatPrompt,
    newExampleChatPrompt,
    squashSystemMessages,
    sourceArchive,
    defaultPromptOrderId,
    selectedPromptOrderId,
    Object.hashAll(promptOrders),
    Object.hashAll(prompts),
  );
}

/// Entries that add their text to a request when the conversation calls
/// for them.
final class Worldbook extends CatalogResource {
  Worldbook({
    required super.id,
    required super.name,
    required List<WorldbookEntry> entries,
    this.source,
    super.revision,
  }) : entries = List.unmodifiable(entries);

  /// In the order they are listed; what is sent follows each entry's order.
  final List<WorldbookEntry> entries;
  final WorldbookSource? source;

  @override
  ResourceKind get kind => ResourceKind.worldbook;

  @override
  Worldbook withRevision(int revision) => copyWith(revision: revision);

  Worldbook copyWith({
    String? name,
    List<WorldbookEntry>? entries,
    int? revision,
  }) => Worldbook(
    id: id,
    name: name ?? this.name,
    entries: entries ?? this.entries,
    revision: revision ?? this.revision,
    source: source,
  );

  @override
  bool operator ==(Object other) {
    if (other is! Worldbook ||
        other.source != source ||
        other.id != id ||
        other.name != name ||
        other.revision != revision ||
        other.entries.length != entries.length) {
      return false;
    }
    for (var index = 0; index < entries.length; index++) {
      if (other.entries[index] != entries[index]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(id, name, revision, source, Object.hashAll(entries));
}

/// Finds text by a regular expression and puts other text in its place:
/// in the message itself, in what is shown, or in what is sent.
final class RegexRule extends CatalogResource {
  RegexRule({
    required super.id,
    required super.name,
    required this.pattern,
    required this.replacement,
    List<String> trimStrings = const [],
    List<RegexPlacement> placements = const [
      RegexPlacement.userInput,
      RegexPlacement.aiOutput,
    ],
    List<RegexScriptPlacement>? scriptPlacements,
    this.scriptType = RegexScriptType.global,
    this.scriptSource,
    this.scope = RegexScope.message,
    this.enabled = true,
    this.runOnEdit = false,
    this.literalReplacement = false,
    this.macroMode = RegexMacroMode.none,
    this.minDepth,
    this.maxDepth,
    super.revision,
  }) : trimStrings = List.unmodifiable(trimStrings),
       scriptPlacements = List.unmodifiable(
         scriptPlacements ?? placements.map(RegexScriptPlacement.fromExecution),
       );

  /// As written: `/source/flags`, or a bare expression that replaces its
  /// first match only.
  final String pattern;

  /// May refer to groups as `$1` and `$<name>`, to the whole match as
  /// `{{match}}`, and use macros.
  final String replacement;

  /// Removed from what a group captured before it is put in.
  final List<String> trimStrings;

  /// Known source targets, with a distinct runtime target for every entry.
  final List<RegexScriptPlacement> scriptPlacements;
  final RegexScriptType scriptType;

  /// The bounded original document; execution never reads it.
  final RegexScriptSource? scriptSource;

  /// Projection used by the existing editor and every execution path.
  late final List<RegexPlacement> placements = List.unmodifiable([
    for (final target in scriptPlacements) target.executionPlacement,
  ]);

  bool get canExecute =>
      enabled && placements.isNotEmpty && scriptType != RegexScriptType.unknown;
  final RegexScope scope;
  final bool enabled;

  /// Whether the rule runs again when a message is edited by hand.
  final bool runOnEdit;

  /// Migrated fixed-width rules inserted their replacement literally rather
  /// than interpreting captures or macros. Keep that meaning on reload.
  final bool literalReplacement;
  final RegexMacroMode macroMode;

  /// The rule leaves alone messages fewer than [minDepth] or more than
  /// [maxDepth] back from the latest, which is at depth 0. Null sets no limit.
  final int? minDepth;
  final int? maxDepth;

  @override
  ResourceKind get kind => ResourceKind.regex;

  @override
  RegexRule withRevision(int revision) => copyWith(revision: revision);

  RegexRule copyWith({
    String? name,
    String? pattern,
    String? replacement,
    List<String>? trimStrings,
    List<RegexPlacement>? placements,
    List<RegexScriptPlacement>? scriptPlacements,
    RegexScriptType? scriptType,
    RegexScriptSource? Function()? scriptSource,
    RegexScope? scope,
    bool? enabled,
    bool? runOnEdit,
    bool? literalReplacement,
    RegexMacroMode? macroMode,
    int? Function()? minDepth,
    int? Function()? maxDepth,
    int? revision,
  }) => RegexRule(
    id: id,
    name: name ?? this.name,
    pattern: pattern ?? this.pattern,
    replacement: replacement ?? this.replacement,
    trimStrings: trimStrings ?? this.trimStrings,
    scriptPlacements:
        scriptPlacements ??
        (placements == null
            ? this.scriptPlacements
            : placements.map(RegexScriptPlacement.fromExecution).toList()),
    scriptType: scriptType ?? this.scriptType,
    scriptSource: scriptSource == null ? this.scriptSource : scriptSource(),
    scope: scope ?? this.scope,
    enabled: enabled ?? this.enabled,
    runOnEdit: runOnEdit ?? this.runOnEdit,
    literalReplacement: literalReplacement ?? this.literalReplacement,
    macroMode: macroMode ?? this.macroMode,
    minDepth: minDepth == null ? this.minDepth : minDepth(),
    maxDepth: maxDepth == null ? this.maxDepth : maxDepth(),
    revision: revision ?? this.revision,
  );

  @override
  bool operator ==(Object other) {
    if (other is! RegexRule ||
        other.id != id ||
        other.name != name ||
        other.revision != revision ||
        other.pattern != pattern ||
        other.replacement != replacement ||
        other.scope != scope ||
        other.enabled != enabled ||
        other.runOnEdit != runOnEdit ||
        other.literalReplacement != literalReplacement ||
        other.macroMode != macroMode ||
        other.minDepth != minDepth ||
        other.maxDepth != maxDepth ||
        other.trimStrings.length != trimStrings.length ||
        other.scriptSource != scriptSource ||
        other.scriptType != scriptType ||
        other.scriptPlacements.length != scriptPlacements.length) {
      return false;
    }
    for (var index = 0; index < trimStrings.length; index++) {
      if (other.trimStrings[index] != trimStrings[index]) {
        return false;
      }
    }
    for (var index = 0; index < scriptPlacements.length; index++) {
      if (other.scriptPlacements[index] != scriptPlacements[index]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    revision,
    pattern,
    replacement,
    scope,
    enabled,
    runOnEdit,
    literalReplacement,
    macroMode,
    minDepth,
    maxDepth,
    Object.hashAll(trimStrings),
    Object.hashAll(scriptPlacements),
    scriptType,
    scriptSource,
  );
}

final class QuickPhrase extends CatalogResource {
  const QuickPhrase({
    required super.id,
    required super.name,
    required this.actionName,
    required this.text,
    super.revision,
  });
  final String actionName;
  final String text;
  @override
  ResourceKind get kind => ResourceKind.quickPhrase;
  @override
  QuickPhrase withRevision(int revision) => QuickPhrase(
    id: id,
    name: name,
    actionName: actionName,
    text: text,
    revision: revision,
  );
}

/// Shared bindings belong to a character, independently of any conversation.
/// An entry with a null primary explicitly clears the legacy card binding.
final class CharacterWorldbookBinding {
  CharacterWorldbookBinding({
    this.primaryId,
    List<String> additionalIds = const [],
  }) : additionalIds = List.unmodifiable(additionalIds);

  final String? primaryId;
  final List<String> additionalIds;

  @override
  bool operator ==(Object other) {
    if (other is! CharacterWorldbookBinding ||
        primaryId != other.primaryId ||
        additionalIds.length != other.additionalIds.length) {
      return false;
    }
    for (var index = 0; index < additionalIds.length; index++) {
      if (additionalIds[index] != other.additionalIds[index]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(primaryId, Object.hashAll(additionalIds));
}

final class ResourceCatalogSnapshot {
  ResourceCatalogSnapshot({
    List<Preset> presets = const [],
    List<Worldbook> worldbooks = const [],
    List<RegexRule> regexRules = const [],
    List<QuickPhrase> quickPhrases = const [],
    this.defaultPresetId,
    List<String> defaultWorldbookIds = const [],
    Map<String, CharacterWorldbookBinding> characterWorldbookBindings =
        const {},
    this.projectedCharacterId,
    this.revision = 0,
  }) : presets = List.unmodifiable(presets),
       worldbooks = List.unmodifiable(worldbooks),
       regexRules = List.unmodifiable(regexRules),
       quickPhrases = List.unmodifiable(quickPhrases),
       defaultWorldbookIds = List.unmodifiable(defaultWorldbookIds),
       characterWorldbookBindings = Map.unmodifiable(
         characterWorldbookBindings,
       );

  static const maxWorldbooksPerBinding = 32;

  final List<Preset> presets;
  final List<Worldbook> worldbooks;
  final List<RegexRule> regexRules;
  final List<QuickPhrase> quickPhrases;
  final String? defaultPresetId;
  final List<String> defaultWorldbookIds;
  final Map<String, CharacterWorldbookBinding> characterWorldbookBindings;

  /// Request-only owner context supplied by load/projectForCharacter; never
  /// serialized or copied into a session's resource selection.
  final String? projectedCharacterId;
  final int revision;

  CharacterWorldbookBinding worldbookBindingForCharacter(
    String? characterId, {
    String? legacyPrimaryId,
  }) =>
      characterWorldbookBindings[characterId] ??
      CharacterWorldbookBinding(primaryId: legacyPrimaryId);

  ResourceCatalogSnapshot copyWith({
    List<Preset>? presets,
    List<Worldbook>? worldbooks,
    List<RegexRule>? regexRules,
    List<QuickPhrase>? quickPhrases,
    String? Function()? defaultPresetId,
    List<String>? defaultWorldbookIds,
    Map<String, CharacterWorldbookBinding>? characterWorldbookBindings,
    String? Function()? projectedCharacterId,
    int? revision,
  }) => ResourceCatalogSnapshot(
    presets: presets ?? this.presets,
    worldbooks: worldbooks ?? this.worldbooks,
    regexRules: regexRules ?? this.regexRules,
    quickPhrases: quickPhrases ?? this.quickPhrases,
    defaultPresetId: defaultPresetId == null
        ? this.defaultPresetId
        : defaultPresetId(),
    defaultWorldbookIds: defaultWorldbookIds ?? this.defaultWorldbookIds,
    characterWorldbookBindings:
        characterWorldbookBindings ?? this.characterWorldbookBindings,
    projectedCharacterId: projectedCharacterId == null
        ? this.projectedCharacterId
        : projectedCharacterId(),
    revision: revision ?? this.revision,
  );

  List<CatalogResource> resources(ResourceKind kind) => switch (kind) {
    ResourceKind.preset => presets,
    ResourceKind.worldbook => worldbooks,
    ResourceKind.regex => regexRules,
    ResourceKind.quickPhrase => quickPhrases,
  };
}
