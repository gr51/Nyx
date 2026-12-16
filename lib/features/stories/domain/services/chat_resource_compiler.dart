// 解析会话选用的资源并固定修订：给出生效的预设、激活的世界书正文和待执行的正则规则。
import 'dart:math';

import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/features/chat_resources/domain/models/activated_lore.dart';
import 'package:nyx/features/chat_resources/domain/models/prompt_generation_mode.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_character_filter.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_compatibility.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_order_projection.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/worldbook_activation.dart';

import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_pin.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';

import '../models/chat_prompt_variables.dart';

enum ChatResourceCompileFailureKind { missing, changed, invalid, limit }

/// A recoverable resource failure. Diagnostics never contain conversation text.
final class ChatResourceCompileException implements Exception {
  const ChatResourceCompileException(
    this.kind,
    this.message, {
    this.resourceKind,
    this.resourceId,
  });

  final ChatResourceCompileFailureKind kind;
  final String message;
  final ResourceKind? resourceKind;
  final String? resourceId;

  @override
  String toString() => 'ChatResourceCompileException(${kind.name}, $message)';
}

/// A per-attempt plan. List order records effect order; no catalog is retained.
///
/// Pins include disabled/no-hit request resources, never draft-only phrases.
final class ChatResourceCompileResult {
  ChatResourceCompileResult({
    required List<ChatResourcePin> pins,
    this.preset,
    this.lore = const ActivatedLore.none(),
    this.timing = const WorldbookTimingState.empty(),
    Iterable<String> unappliedTokenBudgetBookIds = const [],
    List<RegexRule> rules = const [],
  }) : pins = List.unmodifiable(pins),
       unappliedTokenBudgetBookIds = Set.unmodifiable(
         unappliedTokenBudgetBookIds,
       ),
       rules = List.unmodifiable(rules);

  final List<ChatResourcePin> pins;

  /// The preset in effect, which lays out and samples the request.
  final Preset? preset;

  /// Text of the activated worldbook entries, sorted by where it is sent.
  final ActivatedLore lore;
  final WorldbookTimingState timing;

  /// Books with a token budget that had no tokenizer for this candidate.
  final Set<String> unappliedTokenBudgetBookIds;

  /// The rules switched on, in the order they run. Running them is left to
  /// the caller, for matching may not be done in passing.
  final List<RegexRule> rules;
}

/// Pure, synchronous compilation from the conversation.
///
/// Messages are the conversation as kept, ending in the current user prompt.
/// Opted-in match sources come from the session's macro values, including its
/// character overrides; preset text and prompt-only rewrites are never scan
/// sources. See [activateWorldbooks] for how entries are chosen.
///
/// Compilation either returns a whole immutable plan or throws a typed
/// failure without modifying any input.
final class ChatResourceCompiler {
  const ChatResourceCompiler();

  static const int maxResourcesPerKind = 32;

  /// Defaults, one character owner and this session each have a bounded list.
  static const int maxWorldbookResources =
      ResourceCatalogSnapshot.maxWorldbooksPerBinding * 2 + maxResourcesPerKind;
  static const int maxPins =
      1 + maxWorldbookResources + ResourceCatalogLimits.resourcesPerKind;

  /// The resources a turn uses, in effect order: what [selection] and the
  /// global default name, or on a retry exactly what [retryPins] fixed. An
  /// empty retry list intentionally means no resources at all, the default
  /// preset included.
  List<CatalogResource> resolve({
    required ResourceCatalogSnapshot catalog,
    required ChatResourceSelection selection,
    String? characterId,
    List<ChatResourcePin>? retryPins,
  }) {
    final effective = selection.effectiveCatalog(catalog);
    final ownerId = characterId ?? effective.projectedCharacterId;
    final resources = retryPins == null
        ? _resolveNew(effective, selection, characterId: ownerId)
        : _resolveRetry(effective, retryPins);
    return [
      for (final resource in resources)
        if (resource is Preset)
          projectPresetForOwner(resource, ownerId: ownerId)
        else
          resource,
    ];
  }

  /// The rules among [resources] that are switched on, in running order.
  static List<RegexRule> rulesOf(List<CatalogResource> resources) => [
    for (final rule in resources.whereType<RegexRule>())
      if (rule.enabled) rule,
  ];

  /// Macros expand worldbook keys/text; [WorldbookScanSettings.includeNames]
  /// controls speaker names in scanned messages. [random] decides entry probabilities and group draws.
  ChatResourceCompileResult compile({
    required List<CatalogResource> resources,
    required List<ChatMessage> messages,
    MacroContext? macros,
    WorldbookCharacterContext? character,
    ChatPromptVariables? promptVariables,
    Random? random,
    WorldbookTimingState timing = const WorldbookTimingState.empty(),
    int? messageCount,
    WorldbookScanSettings worldbookSettings = const WorldbookScanSettings(),
    PromptGenerationMode generationMode = PromptGenerationMode.normal,
    WorldbookTokenizer? tokenizer,
  }) {
    if (messages.isEmpty || messages.last.role != ChatMessageRole.user) {
      throw const ChatResourceCompileException(
        ChatResourceCompileFailureKind.invalid,
        'Messages must end in the current user prompt',
      );
    }
    final activation = evaluateWorldbooks(
      books: resources.whereType<Worldbook>().toList(),
      messages: _scanMessages(messages, macros, worldbookSettings.includeNames),
      sources: _matchSources(macros),
      character: character,
      expand: macros == null
          ? null
          : (text) => expandMacros(
              text,
              macros,
              variables: promptVariables?.macros,
              templateVariables: promptVariables?.template,
            ),
      random: random,
      timing: timing,
      settings: worldbookSettings,
      generationMode: generationMode,
      tokenizer: tokenizer,
      messageCount: messageCount,
    );
    return _compiled(resources, activation, generationMode);
  }

  Future<ChatResourceCompileResult> compileAsync({
    required List<CatalogResource> resources,
    required List<ChatMessage> messages,
    MacroContext? macros,
    WorldbookCharacterContext? character,
    ChatPromptVariables? promptVariables,
    Random? random,
    WorldbookTimingState timing = const WorldbookTimingState.empty(),
    int? messageCount,
    WorldbookScanSettings worldbookSettings = const WorldbookScanSettings(),
    PromptGenerationMode generationMode = PromptGenerationMode.normal,
    bool hasCurrentUserMessage = true,
    bool handlesWorldbooks = false,
    RegexMatcher? regexMatcher,
    WorldbookTokenizer? tokenizer,
  }) async {
    if (hasCurrentUserMessage &&
        (messages.isEmpty || messages.last.role != ChatMessageRole.user)) {
      throw const ChatResourceCompileException(
        ChatResourceCompileFailureKind.invalid,
        'Messages must end in the current user prompt',
      );
    }
    if (handlesWorldbooks) {
      return _compiled(
        resources,
        WorldbookActivationResult(const ActivatedLore.none(), timing),
        generationMode,
      );
    }
    final activation = await evaluateWorldbooksAsync(
      books: resources.whereType<Worldbook>().toList(),
      messages: _scanMessages(messages, macros, worldbookSettings.includeNames),
      sources: _matchSources(macros),
      character: character,
      expand: macros == null
          ? null
          : (text) => expandMacros(
              text,
              macros,
              variables: promptVariables?.macros,
              templateVariables: promptVariables?.template,
            ),
      random: random,
      timing: timing,
      messageCount: messageCount,
      settings: worldbookSettings,
      generationMode: generationMode,
      tokenizer: tokenizer,
      regexMatcher: regexMatcher,
    );
    return _compiled(resources, activation, generationMode);
  }

  // 旁白/system 没有角色发言者，不添加角色名，避免误激活角色名关键词。
  List<String> _scanMessages(
    List<ChatMessage> messages,
    MacroContext? macros,
    bool includeNames,
  ) => [
    for (final message in messages)
      if (!includeNames ||
          macros == null ||
          message.role == ChatMessageRole.system)
        message.content
      else
        '${message.role == ChatMessageRole.user ? macros.userName : macros.charName}: ${message.content}',
  ];

  Map<WorldbookMatchSource, String> _matchSources(MacroContext? macros) => {
    for (final source in WorldbookMatchSource.values)
      source:
          macros?.values[switch (source) {
            WorldbookMatchSource.personaDescription => MacroValue.persona,
            WorldbookMatchSource.characterDescription => MacroValue.description,
            WorldbookMatchSource.characterPersonality => MacroValue.personality,
            WorldbookMatchSource.characterDepthPrompt => MacroValue.depthPrompt,
            WorldbookMatchSource.scenario => MacroValue.scenario,
            WorldbookMatchSource.creatorNotes => MacroValue.creatorNotes,
          }] ??
          '',
  };

  ChatResourceCompileResult _compiled(
    List<CatalogResource> resources,
    WorldbookActivationResult activation,
    PromptGenerationMode generationMode,
  ) {
    final preset = resources.whereType<Preset>().firstOrNull;
    return ChatResourceCompileResult(
      preset: preset?.copyWith(
        requestPrompts: presetRequestPrompts(
          preset,
          generationMode: generationMode,
        ),
      ),
      lore: activation.lore,
      timing: activation.timing,
      unappliedTokenBudgetBookIds: activation.unappliedTokenBudgetBookIds,
      rules: rulesOf(resources),
      pins: [
        for (final resource in resources)
          ChatResourcePin(
            kind: resource.kind,
            id: resource.id,
            revision: resource.revision,
          ),
      ],
    );
  }

  List<CatalogResource> _resolveNew(
    ResourceCatalogSnapshot catalog,
    ChatResourceSelection selection, {
    String? characterId,
  }) {
    if ((selection.presetMode == ChatPresetMode.selected) !=
        (selection.presetId != null)) {
      throw const ChatResourceCompileException(
        ChatResourceCompileFailureKind.invalid,
        'Invalid preset selection',
      );
    }
    final presetId = switch (selection.presetMode) {
      ChatPresetMode.inherit => catalog.defaultPresetId,
      ChatPresetMode.none => null,
      ChatPresetMode.selected => selection.presetId,
    };
    final resources = <CatalogResource>[
      if (presetId != null) _lookup(catalog, ResourceKind.preset, presetId),
    ];
    if (characterId != null && !_validId(characterId)) {
      throw const ChatResourceCompileException(
        ChatResourceCompileFailureKind.invalid,
        'Invalid character binding owner',
      );
    }
    final binding = catalog.worldbookBindingForCharacter(
      characterId,
      legacyPrimaryId: selection.characterWorldbookId,
    );
    _checkedIds([?binding.primaryId, ...binding.additionalIds]);
    final sessionIds = _checkedIds(selection.worldbookIds);
    final seenBooks = <String>{};
    void addBook(String id) {
      if (seenBooks.add(id)) {
        resources.add(_lookup(catalog, ResourceKind.worldbook, id));
      }
    }

    // Preserve the legacy primary's explicit session position and tolerate a
    // deleted legacy card book. An explicit character binding is authoritative,
    // including a null primary; it never revives the legacy field.
    final primaryId = binding.primaryId;
    if (primaryId != null && !sessionIds.contains(primaryId)) {
      if (catalog.characterWorldbookBindings.containsKey(characterId) ||
          catalog.worldbooks.any((book) => book.id == primaryId)) {
        addBook(primaryId);
      }
    }
    for (final id in binding.additionalIds) {
      addBook(id);
    }
    for (final id in _checkedIds(catalog.defaultWorldbookIds)) {
      addBook(id);
    }
    for (final id in sessionIds) {
      addBook(id);
    }
    final regexIds = selection.effectiveRegexIds(catalog);
    if (regexIds.length > ResourceCatalogLimits.resourcesPerKind) {
      throw const ChatResourceCompileException(
        ChatResourceCompileFailureKind.limit,
        'Too many active regex rules',
      );
    }
    for (final id in regexIds) {
      resources.add(_lookup(catalog, ResourceKind.regex, id));
    }
    return resources;
  }

  List<CatalogResource> _resolveRetry(
    ResourceCatalogSnapshot catalog,
    List<ChatResourcePin> pins,
  ) {
    if (pins.length > maxPins) {
      throw const ChatResourceCompileException(
        ChatResourceCompileFailureKind.limit,
        'Retry resource count exceeds its limit',
      );
    }
    final seen = <(ResourceKind, String)>{};
    final counts = <ResourceKind, int>{};
    final resources = <CatalogResource>[];
    for (final pin in pins) {
      if (pin.kind == ResourceKind.quickPhrase ||
          pin.revision < 1 ||
          !seen.add((pin.kind, pin.id))) {
        throw ChatResourceCompileException(
          ChatResourceCompileFailureKind.invalid,
          'Invalid retry resource pin',
          resourceKind: pin.kind,
          resourceId: pin.id,
        );
      }
      final count = (counts[pin.kind] ?? 0) + 1;
      counts[pin.kind] = count;
      final most = switch (pin.kind) {
        ResourceKind.preset => 1,
        ResourceKind.worldbook => maxWorldbookResources,
        ResourceKind.regex => ResourceCatalogLimits.resourcesPerKind,
        _ => maxResourcesPerKind,
      };
      if (count > most) {
        throw const ChatResourceCompileException(
          ChatResourceCompileFailureKind.limit,
          'Retry resource count exceeds its per-kind limit',
        );
      }
      final resource = _lookup(catalog, pin.kind, pin.id);
      if (resource.revision != pin.revision) {
        throw ChatResourceCompileException(
          ChatResourceCompileFailureKind.changed,
          'A pinned resource revision has changed',
          resourceKind: pin.kind,
          resourceId: pin.id,
        );
      }
      resources.add(resource);
    }
    return resources;
  }

  List<String> _checkedIds(List<String> ids) {
    if (ids.length > maxResourcesPerKind) {
      throw const ChatResourceCompileException(
        ChatResourceCompileFailureKind.limit,
        'Resource selection count exceeds its limit',
      );
    }
    if (ids.toSet().length != ids.length) {
      throw const ChatResourceCompileException(
        ChatResourceCompileFailureKind.invalid,
        'Duplicate resource selection',
      );
    }
    return ids;
  }

  CatalogResource _lookup(
    ResourceCatalogSnapshot catalog,
    ResourceKind kind,
    String id,
  ) {
    if (!_validId(id)) {
      throw ChatResourceCompileException(
        ChatResourceCompileFailureKind.invalid,
        'Invalid resource identifier',
        resourceKind: kind,
        resourceId: id,
      );
    }
    final Iterable<CatalogResource> candidates = switch (kind) {
      ResourceKind.preset => catalog.presets,
      ResourceKind.worldbook => catalog.worldbooks,
      ResourceKind.regex => catalog.regexRules,
      ResourceKind.quickPhrase => catalog.quickPhrases,
    };
    CatalogResource? found;
    for (final resource in candidates) {
      if (resource.id != id) continue;
      if (found != null || resource.kind != kind || resource.revision < 1) {
        throw ChatResourceCompileException(
          ChatResourceCompileFailureKind.invalid,
          'Ambiguous or invalid catalog resource',
          resourceKind: kind,
          resourceId: id,
        );
      }
      found = resource;
    }
    if (found == null) {
      throw ChatResourceCompileException(
        ChatResourceCompileFailureKind.missing,
        'A selected or pinned resource is unavailable',
        resourceKind: kind,
        resourceId: id,
      );
    }
    return found;
  }

  bool _validId(String id) {
    if (id.isEmpty || id.length > 96) return false;
    for (var index = 0; index < id.length; index++) {
      final unit = id.codeUnitAt(index);
      final alphanumeric =
          (unit >= 0x30 && unit <= 0x39) ||
          (unit >= 0x41 && unit <= 0x5a) ||
          (unit >= 0x61 && unit <= 0x7a);
      if (!alphanumeric && (index == 0 || (unit != 0x5f && unit != 0x2d))) {
        return false;
      }
    }
    return true;
  }
}
