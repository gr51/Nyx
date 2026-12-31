// 定义世界书词条：触发条件、匹配方式、在请求中的位置，以及递归与分组行为。
import 'package:nyx/domain/models/prompt_role.dart';

import 'worldbook_compatibility.dart';

/// How the secondary keys narrow an entry whose primary key matched.
enum WorldbookKeyLogic {
  /// At least one secondary key is present.
  andAny,

  /// At least one secondary key is absent.
  notAll,

  /// No secondary key is present.
  notAny,

  /// Every secondary key is present.
  andAll,
}

/// Where the text of an activated entry is sent.
enum WorldbookPosition {
  beforeCharacter,
  afterCharacter,
  examplesTop,
  examplesBottom,

  /// Between the messages of the conversation, at the entry's depth and role.
  atDepth,
}

final class WorldbookEntry {
  WorldbookEntry({
    required this.id,
    this.name = '',
    List<String> keys = const [],
    List<String> secondaryKeys = const [],
    this.logic = WorldbookKeyLogic.andAny,
    this.content = '',
    this.constant = false,
    this.enabled = true,
    this.order = defaultOrder,
    this.position = WorldbookPosition.beforeCharacter,
    this.depth = defaultDepth,
    this.role = PromptRole.system,
    this.probability = 100,
    this.caseSensitive,
    this.matchWholeWords,
    this.scanDepth,
    this.excludeRecursion = false,
    this.preventRecursion = false,
    this.delayUntilRecursion = false,
    this.sticky,
    this.cooldown,
    this.delay,
    this.ignoreBudget = false,
    this.group = '',
    this.groupOverride = false,
    this.groupWeight = defaultGroupWeight,
    this.compatibility = const WorldbookEntryCompatibility.none(),
  }) : keys = List.unmodifiable(keys),
       secondaryKeys = List.unmodifiable(secondaryKeys);

  static const defaultOrder = 100;
  static const maxOrder = 99999;
  static const defaultDepth = 4;
  static const maxDepth = 999;
  static const maxScanDepth = 1000;
  static const defaultGroupWeight = 100;
  static const maxGroupWeight = 10000;
  static const maxTiming = 10000;

  final String id;

  /// A title for the list; never sent.
  final String name;

  /// Any of these found in the scanned text activates the entry.
  final List<String> keys;

  /// Checked with [logic] once a primary key matched; empty checks nothing.
  final List<String> secondaryKeys;
  final WorldbookKeyLogic logic;
  final String content;

  /// Activates without any key.
  final bool constant;
  final bool enabled;

  /// A higher value is considered first and ends up later in its position.
  final int order;
  /// Native position; an external AN/outlet position in compatibility takes
  /// precedence and must never fall back to this bucket at runtime.
  final WorldbookPosition position;

  /// Read for [WorldbookPosition.atDepth] only: messages to count up from
  /// the end of the history, and whom the text is sent as.
  final int depth;
  final PromptRole role;

  /// Percent chance that a matching entry is sent.
  final int probability;

  /// Null follows the scan settings in effect.
  final bool? caseSensitive;
  final bool? matchWholeWords;

  /// How many of the latest messages are scanned; null follows the settings.
  final int? scanDepth;

  /// Not activated by the text of other entries.
  final bool excludeRecursion;

  /// Its own text activates no other entry.
  final bool preventRecursion;

  /// Only activated by the text of other entries.
  final bool delayUntilRecursion;

  /// Message interval starting at activation, with an exclusive end.
  final int? sticky;

  /// Message interval after activation, or after sticky expires.
  final int? cooldown;

  /// Minimum conversation message count before the entry can activate.
  final int? delay;

  /// Sent even when the length budget is used up.
  final bool ignoreBudget;

  /// Comma-separated group names. Of the entries activated together in one
  /// group only one is sent.
  final String group;

  /// Wins its group over entries chosen by weight.
  final bool groupOverride;
  final int groupWeight;
  final WorldbookEntryCompatibility compatibility;

  num get recursionDelayLevel => delayUntilRecursion
      ? (compatibility.recursionDelayLevel ?? 1) : 0;

  bool get runtimeSupported => compatibility.unsupportedStrategies.isEmpty;

  /// The names in [group], trimmed, without empties.
  Iterable<String> get groups => group
      .split(',')
      .map((name) => name.trim())
      .where((name) => name.isNotEmpty);

  WorldbookEntry copyWith({
    String? name,
    List<String>? keys,
    List<String>? secondaryKeys,
    WorldbookKeyLogic? logic,
    String? content,
    bool? constant,
    bool? enabled,
    int? order,
    WorldbookPosition? position,
    int? depth,
    PromptRole? role,
    int? probability,
    bool? Function()? caseSensitive,
    bool? Function()? matchWholeWords,
    int? Function()? scanDepth,
    bool? excludeRecursion,
    bool? preventRecursion,
    bool? delayUntilRecursion,
    int? Function()? sticky,
    int? Function()? cooldown,
    int? Function()? delay,
    bool? ignoreBudget,
    String? group,
    bool? groupOverride,
    int? groupWeight,
    String? id,
    WorldbookEntryCompatibility? compatibility,
  }) => WorldbookEntry(
    id: id ?? this.id,
    name: name ?? this.name,
    keys: keys ?? this.keys,
    secondaryKeys: secondaryKeys ?? this.secondaryKeys,
    logic: logic ?? this.logic,
    content: content ?? this.content,
    constant: constant ?? this.constant,
    enabled: enabled ?? this.enabled,
    order: order ?? this.order,
    position: position ?? this.position,
    depth: depth ?? this.depth,
    role: role ?? this.role,
    probability: probability ?? this.probability,
    caseSensitive: caseSensitive == null ? this.caseSensitive : caseSensitive(),
    matchWholeWords: matchWholeWords == null
        ? this.matchWholeWords
        : matchWholeWords(),
    scanDepth: scanDepth == null ? this.scanDepth : scanDepth(),
    excludeRecursion: excludeRecursion ?? this.excludeRecursion,
    preventRecursion: preventRecursion ?? this.preventRecursion,
    delayUntilRecursion: delayUntilRecursion ?? this.delayUntilRecursion,
    sticky: sticky == null ? this.sticky : sticky(),
    cooldown: cooldown == null ? this.cooldown : cooldown(),
    delay: delay == null ? this.delay : delay(),
    ignoreBudget: ignoreBudget ?? this.ignoreBudget,
    group: group ?? this.group,
    groupOverride: groupOverride ?? this.groupOverride,
    groupWeight: groupWeight ?? this.groupWeight,
    compatibility: compatibility ?? (position != null && position != this.position
        ? this.compatibility.copyWith(position: () => null)
        : this.compatibility),
  );

  /// Everything but the two key lists.
  List<Object?> get _scalars => [
    id,
    name,
    logic,
    content,
    constant,
    enabled,
    order,
    position,
    depth,
    role,
    probability,
    caseSensitive,
    matchWholeWords,
    scanDepth,
    excludeRecursion,
    preventRecursion,
    delayUntilRecursion,
    sticky,
    cooldown,
    delay,
    ignoreBudget,
    group,
    groupOverride,
    groupWeight,
    compatibility,
  ];

  @override
  bool operator ==(Object other) =>
      other is WorldbookEntry &&
      _same(_scalars, other._scalars) &&
      _same(keys, other.keys) &&
      _same(secondaryKeys, other.secondaryKeys);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(_scalars),
    Object.hashAll(keys),
    Object.hashAll(secondaryKeys),
  );
}

bool _same(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var index = 0; index < a.length; index++) {
    if (a[index] != b[index]) {
      return false;
    }
  }
  return true;
}
