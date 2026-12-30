// 正则规则编辑页的草稿：文字输入框与各项选择，合成待保存的规则。
import 'package:flutter/widgets.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/services/regex_rules.dart';

final class RegexRuleDraft {
  RegexRuleDraft(this.initial)
    : name = TextEditingController(text: initial.name),
      pattern = TextEditingController(text: initial.pattern),
      replacement = TextEditingController(text: initial.replacement),
      trimStrings = TextEditingController(text: initial.trimStrings.join('\n')),
      minDepth = TextEditingController(text: '${initial.minDepth ?? ''}'),
      maxDepth = TextEditingController(text: '${initial.maxDepth ?? ''}'),
      choices = ValueNotifier(initial);

  /// The rule as it was opened.
  final RegexRule initial;

  final TextEditingController name;
  final TextEditingController pattern;
  final TextEditingController replacement;

  /// One per line.
  final TextEditingController trimStrings;

  /// Empty sets no limit.
  final TextEditingController minDepth;
  final TextEditingController maxDepth;

  /// Everything that is chosen rather than typed, held as a rule of which
  /// only those fields are read.
  final ValueNotifier<RegexRule> choices;

  List<TextEditingController> get _controllers => [
    name,
    pattern,
    replacement,
    trimStrings,
    minDepth,
    maxDepth,
  ];

  /// Notifies whenever [value] may have changed.
  late final Listenable changes = Listenable.merge([choices, ..._controllers]);

  void choose(RegexRule Function(RegexRule chosen) change) =>
      choices.value = change(choices.value);

  /// What the page says. A field that is hidden goes unchecked, so one that
  /// does not hold a usable value counts as left the way it was opened.
  RegexRule get value {
    final trims = trimStrings.text == initial.trimStrings.join('\n')
        ? initial.trimStrings
        : regexTrimStringsFromText(trimStrings.text);
    return choices.value.copyWith(
      name: name.text.trim(),
      pattern: pattern.text,
      replacement: replacement.text,
      trimStrings: regexTrimStringsProblem(trims) == null
          ? trims
          : initial.trimStrings,
      minDepth: () => _depth(minDepth, initial.minDepth),
      maxDepth: () => _depth(maxDepth, initial.maxDepth),
    );
  }

  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    choices.dispose();
  }
}

int? _depth(TextEditingController controller, int? fallback) {
  if (controller.text.isEmpty) return null;
  final number = int.tryParse(controller.text);
  return number == null ||
          number < 0 ||
          number > ResourceCatalogLimits.regexDepth
      ? fallback
      : number;
}
