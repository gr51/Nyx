// 定义预设条目的内容、请求位置与生效的生成时机。
import 'package:nyx/domain/models/prompt_role.dart';

import 'prompt_generation_mode.dart';

/// What a preset prompt stands for besides plain text of its own.
///
/// [main] and [postHistory] carry text that a character card may replace.
/// The others are filled from the conversation and ignore their own text.
enum PresetSlot {
  main,
  loreBefore,
  persona,
  description,
  personality,
  scenario,
  loreAfter,
  examples,
  history,
  postHistory;

  /// Whether the prompt's own text is sent.
  bool get hasContent => this == main || this == postHistory;

  /// Whether the prompt may be placed between the messages of the history.
  bool get allowsDepth => this != examples && this != history;
}

/// An unrestricted prompt runs for all modes; a restriction names at least
/// one supported mode. Unsupported external values never enter this type.
final class PresetGenerationTriggers {
  const PresetGenerationTriggers.unrestricted()
    : modes = const <PromptGenerationMode>{};

  PresetGenerationTriggers.only(Iterable<PromptGenerationMode> modes)
    : modes = Set.unmodifiable(modes) {
    if (this.modes.isEmpty) throw ArgumentError('Expected a generation mode');
  }

  final Set<PromptGenerationMode> modes;

  bool get isUnrestricted => modes.isEmpty;
  bool matches(PromptGenerationMode mode) =>
      isUnrestricted || modes.contains(mode);

  @override
  bool operator ==(Object other) =>
      other is PresetGenerationTriggers &&
      modes.length == other.modes.length &&
      modes.containsAll(other.modes);

  @override
  int get hashCode => Object.hashAllUnordered(modes);
}

/// One entry of a preset. Its place in the preset's list is its place in the
/// request, unless [depth] puts it inside the conversation instead.
final class PresetPrompt {
  const PresetPrompt({
    required this.id,
    required this.name,
    this.slot,
    this.role = PromptRole.system,
    this.content = '',
    this.enabled = true,
    this.depth,
    this.order = defaultOrder,
    this.cardOverride = true,
    this.generationTriggers = const PresetGenerationTriggers.unrestricted(),
  });

  static const maxDepth = 999;
  static const maxOrder = 9999;
  static const defaultDepth = 4;

  /// Where notes that come from outside the preset are sorted as well.
  static const defaultOrder = 100;

  final String id;
  final String name;

  /// Null for a prompt that is nothing but its own text.
  final PresetSlot? slot;
  final PromptRole role;
  final String content;
  final bool enabled;

  /// Messages to count up from the end of the history, the current prompt
  /// included; null keeps the prompt where it stands in the list.
  final int? depth;

  /// Among prompts at one depth, a higher value ends up later.
  final int order;

  /// Lets a card's own instruction take the place of [content]. Only read for
  /// [PresetSlot.main] and [PresetSlot.postHistory].
  final bool cardOverride;

  /// Separate from the order's switch; an enabled prompt can target one mode.
  final PresetGenerationTriggers generationTriggers;

  bool get hasContent => slot?.hasContent ?? true;

  PresetPrompt copyWith({
    String? id,
    String? name,
    PromptRole? role,
    String? content,
    bool? enabled,
    int? Function()? depth,
    int? order,
    bool? cardOverride,
    PresetGenerationTriggers? generationTriggers,
  }) => PresetPrompt(
    id: id ?? this.id,
    slot: slot,
    name: name ?? this.name,
    role: role ?? this.role,
    content: content ?? this.content,
    enabled: enabled ?? this.enabled,
    depth: depth == null ? this.depth : depth(),
    order: order ?? this.order,
    cardOverride: cardOverride ?? this.cardOverride,
    generationTriggers: generationTriggers ?? this.generationTriggers,
  );

  @override
  bool operator ==(Object other) =>
      other is PresetPrompt &&
      other.id == id &&
      other.name == name &&
      other.slot == slot &&
      other.role == role &&
      other.content == content &&
      other.enabled == enabled &&
      other.depth == depth &&
      other.order == order &&
      other.cardOverride == cardOverride &&
      other.generationTriggers == generationTriggers;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    slot,
    role,
    content,
    enabled,
    depth,
    order,
    cardOverride,
    generationTriggers,
  );
}
