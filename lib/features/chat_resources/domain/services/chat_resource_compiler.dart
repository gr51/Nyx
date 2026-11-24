// 将会话资源编译成不可变请求副本与修订钉选，保留角色上下文和原始聊天文本。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/safe_chat_pattern.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_pin.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';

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
    required List<ChatMessage> messages,
    required List<ChatResourcePin> pins,
  }) : messages = List.unmodifiable(messages),
       pins = List.unmodifiable(pins);

  final List<ChatMessage> messages;
  final List<ChatResourcePin> pins;
}

/// Pure, synchronous compilation from raw outbound messages.
///
/// Inputs must end in the current raw user prompt. Only that user message and
/// the last three completed adjacent user/assistant pairs are eligible for
/// replacement. Older users, assistants, and stored/rendered text are untouched.
/// Worldbooks see only RAW text, never preset text or replacement output, so
/// matching cannot recursively activate another entry.
///
/// All size limits count UTF-16 code units. Compilation either returns a whole
/// immutable plan or throws a typed failure without modifying any input.
final class ChatResourceCompiler {
  const ChatResourceCompiler();

  static const int maxRecentCompletedTurns = 3;
  static const int maxScanLength = 2048;
  static const int maxWorldbookEntries = 3;
  static const int maxWorldbookAdditionLength = 1024;
  static const int maxPresetAdditionLength = 8192;
  static const int maxResourcesPerKind = 32;
  static const int maxPins = 1 + maxResourcesPerKind * 2;

  /// `null` retry pins resolve current selections/defaults; an empty retry list
  /// intentionally disables ALL resources, including the default preset.
  ///
  /// With [macros], added preset and worldbook text has its macros expanded.
  /// Limits and matching always apply to the text as the resource stores it.
  ChatResourceCompileResult compile({
    required ResourceCatalogSnapshot catalog,
    required ChatResourceSelection selection,
    required List<ChatMessage> messages,
    List<ChatResourcePin>? retryPins,
    MacroContext? macros,
  }) {
    if (messages.isEmpty || messages.last.role != ChatMessageRole.user) {
      throw const ChatResourceCompileException(
        ChatResourceCompileFailureKind.invalid,
        'Raw messages must end in the current user prompt',
      );
    }
    final resources = retryPins == null
        ? _resolveNew(catalog, selection)
        : _resolveRetry(catalog, retryPins);
    final currentIndex = messages.length - 1;
    final recent = _recentCompletedTurns(messages, currentIndex);

    // All activation reads occur before any outbound replacement.
    final addition = _systemAddition(
      resources,
      messages,
      currentIndex,
      recent,
      macros,
    );
    final effects = _compileRules(resources);
    final eligible = <int>{
      currentIndex,
      ...recent.map((turn) => turn.userIndex),
    };
    final output = List<ChatMessage>.of(messages);
    for (final index in eligible) {
      var text = messages[index].content;
      if (effects.isNotEmpty &&
          text.length > SafeChatPattern.maxMessageLength) {
        throw const ChatResourceCompileException(
          ChatResourceCompileFailureKind.limit,
          'User message exceeds the replacement limit',
        );
      }
      for (final effect in effects) {
        try {
          text = effect.pattern.replace(text, effect.rule.replacement);
        } on FormatException {
          throw ChatResourceCompileException(
            ChatResourceCompileFailureKind.limit,
            'User replacement exceeds its limit',
            resourceKind: ResourceKind.regex,
            resourceId: effect.rule.id,
          );
        }
      }
      output[index] = ChatMessage(role: ChatMessageRole.user, content: text);
    }
    if (addition.isNotEmpty) {
      final systemIndex = messages.indexWhere(
        (message) => message.role == ChatMessageRole.system,
      );
      if (systemIndex < 0) {
        throw const ChatResourceCompileException(
          ChatResourceCompileFailureKind.invalid,
          'Resource additions require the existing character system message',
        );
      }
      final existing = messages[systemIndex].content;
      output[systemIndex] = ChatMessage(
        role: ChatMessageRole.system,
        content: existing.isEmpty ? addition : '$existing\n\n$addition',
      );
    }
    return ChatResourceCompileResult(
      messages: output,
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

  ChatResourceCompileResult compileNewTurn({
    required ResourceCatalogSnapshot catalog,
    required ChatResourceSelection selection,
    required List<ChatMessage> messages,
  }) => compile(catalog: catalog, selection: selection, messages: messages);

  /// The current selection and global default are never consulted on retry.
  ChatResourceCompileResult compileRetry({
    required ResourceCatalogSnapshot catalog,
    required List<ChatMessage> messages,
    required List<ChatResourcePin> pins,
  }) => compile(
    catalog: catalog,
    selection: const ChatResourceSelection.empty(),
    messages: messages,
    retryPins: pins,
  );

  List<CatalogResource> _resolveNew(
    ResourceCatalogSnapshot catalog,
    ChatResourceSelection selection,
  ) {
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
    for (final id in _checkedIds(selection.worldbookIds)) {
      resources.add(_lookup(catalog, ResourceKind.worldbook, id));
    }
    // Execution follows this session's explicit order, not workshop defaults.
    for (final id in _checkedIds(selection.regexRuleIds)) {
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
      if (count > (pin.kind == ResourceKind.preset ? 1 : maxResourcesPerKind)) {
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

  List<_CompletedTurn> _recentCompletedTurns(
    List<ChatMessage> messages,
    int currentIndex,
  ) {
    final turns = <_CompletedTurn>[];
    for (
      var index = currentIndex - 1;
      index > 0 && turns.length < maxRecentCompletedTurns;
      index--
    ) {
      if (messages[index].role == ChatMessageRole.assistant &&
          messages[index - 1].role == ChatMessageRole.user) {
        turns.add(_CompletedTurn(index - 1, index));
        index--;
      }
    }
    return turns;
  }

  String _systemAddition(
    List<CatalogResource> resources,
    List<ChatMessage> messages,
    int currentIndex,
    List<_CompletedTurn> recent,
    MacroContext? macros,
  ) {
    String expand(String text) =>
        macros == null ? text : expandMacros(text, macros);
    var preset = '';
    for (final resource in resources.whereType<Preset>()) {
      if (resource.systemPrompt.length > maxPresetAdditionLength) {
        throw ChatResourceCompileException(
          ChatResourceCompileFailureKind.limit,
          'Preset system prompt exceeds its limit',
          resourceKind: ResourceKind.preset,
          resourceId: resource.id,
        );
      }
      preset = resource.systemPrompt;
    }
    final sources = _scanSources(messages, currentIndex, recent);
    final contents = <String>[];
    final seenEntries = <(String, String)>{};
    final seenContents = <String>{};
    final existingSystem = messages.where(
      (message) => message.role == ChatMessageRole.system,
    );
    // Count the first lore separator as well as separators between entries.
    var loreLength =
        preset.isNotEmpty ||
            (existingSystem.isNotEmpty &&
                existingSystem.first.content.isNotEmpty)
        ? 2
        : 0;
    for (final book in resources.whereType<Worldbook>()) {
      for (final entry in book.entries) {
        if (!entry.enabled ||
            entry.content.isEmpty ||
            !seenEntries.add((book.id, entry.id))) {
          continue;
        }
        final matches =
            entry.constant ||
            entry.keys.any(
              (key) =>
                  key.isNotEmpty &&
                  key.length <= maxScanLength &&
                  sources.any((source) => source.contains(key.toLowerCase())),
            );
        if (!matches || !seenContents.add(entry.content)) continue;
        loreLength += entry.content.length + (contents.isEmpty ? 0 : 2);
        if (loreLength > maxWorldbookAdditionLength) {
          throw ChatResourceCompileException(
            ChatResourceCompileFailureKind.limit,
            'Worldbook additions exceed their limit',
            resourceKind: ResourceKind.worldbook,
            resourceId: book.id,
          );
        }
        contents.add(entry.content);
        if (contents.length == maxWorldbookEntries) break;
      }
      if (contents.length == maxWorldbookEntries) break;
    }
    return [
      if (preset.isNotEmpty) expand(preset),
      for (final content in contents) expand(content),
    ].join('\n\n');
  }

  /// Current prompt prefix first; remaining budget goes to the newest completed
  /// assistant/user suffixes. Sources stay separate to avoid boundary matches.
  List<String> _scanSources(
    List<ChatMessage> messages,
    int currentIndex,
    List<_CompletedTurn> recent,
  ) {
    var remaining = maxScanLength;
    final sources = <String>[];
    void add(String raw, {required bool suffix}) {
      if (remaining == 0 || raw.isEmpty) return;
      final count = raw.length < remaining ? raw.length : remaining;
      final bounded = suffix
          ? raw.substring(raw.length - count)
          : raw.substring(0, count);
      remaining -= count;
      sources.add(bounded.toLowerCase());
    }

    add(messages[currentIndex].content, suffix: false);
    for (final turn in recent) {
      if (remaining == 0) break;
      add(messages[turn.assistantIndex].content, suffix: true);
      add(messages[turn.userIndex].content, suffix: true);
    }
    return sources;
  }

  List<_RuleEffect> _compileRules(List<CatalogResource> resources) {
    final effects = <_RuleEffect>[];
    for (final rule in resources.whereType<RegexRule>()) {
      if (!rule.enabled) continue;
      if (rule.replacement.length > SafeChatPattern.maxReplacementLength) {
        throw ChatResourceCompileException(
          ChatResourceCompileFailureKind.limit,
          'Rule replacement exceeds its limit',
          resourceKind: ResourceKind.regex,
          resourceId: rule.id,
        );
      }
      try {
        effects.add(_RuleEffect(rule, SafeChatPattern.compile(rule.pattern)));
      } on SafeChatPatternLimitException {
        throw ChatResourceCompileException(
          ChatResourceCompileFailureKind.limit,
          'Selected rule pattern exceeds its limit',
          resourceKind: ResourceKind.regex,
          resourceId: rule.id,
        );
      } on FormatException {
        throw ChatResourceCompileException(
          ChatResourceCompileFailureKind.invalid,
          'Selected rule has unsupported pattern syntax',
          resourceKind: ResourceKind.regex,
          resourceId: rule.id,
        );
      }
    }
    return effects;
  }
}

final class _CompletedTurn {
  const _CompletedTurn(this.userIndex, this.assistantIndex);

  final int userIndex;
  final int assistantIndex;
}

final class _RuleEffect {
  const _RuleEffect(this.rule, this.pattern);

  final RegexRule rule;
  final SafeChatPattern pattern;
}
