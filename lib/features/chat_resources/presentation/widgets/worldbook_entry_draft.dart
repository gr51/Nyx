// 词条编辑页的草稿：文字输入框与各项选择，合成待交还的词条。
import 'package:flutter/widgets.dart';

import '../../domain/models/worldbook_character_filter.dart';
import '../../domain/models/worldbook_entry.dart';
import '../../domain/services/worldbook_rules.dart';

final class WorldbookEntryDraft {
  WorldbookEntryDraft(this.initial)
    : name = TextEditingController(text: initial.name),
      keys = TextEditingController(text: initial.keys.join('\n')),
      secondaryKeys = TextEditingController(
        text: initial.secondaryKeys.join('\n'),
      ),
      content = TextEditingController(text: initial.content),
      depth = TextEditingController(text: '${initial.depth}'),
      order = TextEditingController(text: '${initial.order}'),
      probability = TextEditingController(text: '${initial.probability}'),
      scanDepth = TextEditingController(text: '${initial.scanDepth ?? ''}'),
      sticky = TextEditingController(text: '${initial.sticky ?? ''}'),
      cooldown = TextEditingController(text: '${initial.cooldown ?? ''}'),
      delay = TextEditingController(text: '${initial.delay ?? ''}'),
      group = TextEditingController(text: initial.group),
      groupWeight = TextEditingController(text: '${initial.groupWeight}'),
      outletName = TextEditingController(text: initial.compatibility.outletName),
      filterNames = TextEditingController(
        text: initial.compatibility.characterFilterRule?.names.join('\n'),
      ),
      filterTags = TextEditingController(
        text: initial.compatibility.characterFilterRule?.tags.join('\n'),
      ),
      choices = ValueNotifier(initial);

  /// The entry as it was opened.
  final WorldbookEntry initial;

  final TextEditingController name;

  /// One key per line.
  final TextEditingController keys;
  final TextEditingController secondaryKeys;
  final TextEditingController content;
  final TextEditingController depth;
  final TextEditingController order;
  final TextEditingController probability;

  /// Empty follows the scan settings in effect.
  final TextEditingController scanDepth;
  final TextEditingController sticky;
  final TextEditingController cooldown;
  final TextEditingController delay;
  final TextEditingController group;
  final TextEditingController groupWeight;
  final TextEditingController outletName;
  final TextEditingController filterNames;
  final TextEditingController filterTags;

  /// Everything that is chosen rather than typed, held as an entry of which
  /// only those fields are read.
  final ValueNotifier<WorldbookEntry> choices;

  List<TextEditingController> get _controllers => [
    name,
    keys,
    secondaryKeys,
    content,
    depth,
    order,
    probability,
    scanDepth,
    sticky,
    cooldown,
    delay,
    group,
    groupWeight,
    outletName,
    filterNames,
    filterTags,
  ];

  /// Notifies whenever [value] may have changed.
  late final Listenable changes = Listenable.merge([choices, ..._controllers]);

  void choose(WorldbookEntry Function(WorldbookEntry chosen) change) =>
      choices.value = change(choices.value);

  void setFilterMode(bool? isExclude) => choose((entry) => entry.copyWith(
    compatibility: entry.compatibility.copyWith(
      characterFilterRule: () => isExclude == null
          ? null : WorldbookCharacterFilter(isExclude: isExclude),
    ),
  ));

  /// What the page says. A field that is hidden goes unchecked, so one that
  /// does not hold a usable value counts as left the way it was opened.
  WorldbookEntry get value {
    final chosen = choices.value;
    var compatibility = chosen.compatibility;
    if (compatibility.outletName != outletName.text) {
      compatibility = compatibility.copyWith(outletName: outletName.text);
    }
    if (compatibility.characterFilterRule case final filter?) {
      final names = worldbookFilterSelectorsFromText(filterNames.text);
      final tags = worldbookFilterSelectorsFromText(filterTags.text);
      final usable = (names.isNotEmpty || tags.isNotEmpty) &&
          WorldbookCharacterFilter.validSelectors(names) &&
          WorldbookCharacterFilter.validSelectors(tags);
      compatibility = compatibility.copyWith(
        characterFilterRule: () => usable
            ? WorldbookCharacterFilter(
                isExclude: filter.isExclude,
                names: names,
                tags: tags,
              )
            : initial.compatibility.characterFilterRule,
      );
    }
    return chosen.copyWith(
      name: name.text.trim(),
      keys: _keys(keys, initial.keys),
      secondaryKeys: _keys(secondaryKeys, initial.secondaryKeys),
      content: content.text,
      compatibility: compatibility,
      depth: _number(depth, 0, WorldbookEntry.maxDepth) ?? initial.depth,
      order: _number(order, 0, WorldbookEntry.maxOrder) ?? initial.order,
      probability: _number(probability, 0, 100) ?? initial.probability,
      scanDepth: () => scanDepth.text.isEmpty
          ? null
          : _number(scanDepth, 0, WorldbookEntry.maxScanDepth) ??
                initial.scanDepth,
      sticky: () => sticky.text.isEmpty
          ? null
          : _number(sticky, 0, WorldbookEntry.maxTiming) ?? initial.sticky,
      cooldown: () => cooldown.text.isEmpty
          ? null
          : _number(cooldown, 0, WorldbookEntry.maxTiming) ?? initial.cooldown,
      delay: () => delay.text.isEmpty
          ? null
          : _number(delay, 0, WorldbookEntry.maxTiming) ?? initial.delay,
      group: group.text.trim(),
      groupWeight:
          _number(groupWeight, 1, WorldbookEntry.maxGroupWeight) ??
          initial.groupWeight,
    );
  }

  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    choices.dispose();
  }
}

List<String> _keys(TextEditingController controller, List<String> fallback) {
  final keys = worldbookKeysFromText(controller.text);
  return worldbookKeysProblem(keys) == null ? keys : fallback;
}

int? _number(TextEditingController controller, int min, int max) {
  final number = int.tryParse(controller.text);
  return number == null || number < min || number > max ? null : number;
}
