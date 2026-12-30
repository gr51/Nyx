// 表示世界书为一次请求给出的正文，区分普通位置、作者备注边界和仅供宏引用的命名插槽。
import 'package:nyx/domain/models/prompt_role.dart';

/// Text for one depth and role inside the conversation.
typedef LoreAtDepth = ({int depth, PromptRole role, String text});

/// Texts are already expanded and ordered for their own destination.
final class ActivatedLore {
  ActivatedLore({
    List<String> before = const [],
    List<String> after = const [],
    List<String> examplesTop = const [],
    List<String> examplesBottom = const [],
    List<LoreAtDepth> atDepth = const [],
    List<String> beforeAuthorNote = const [],
    List<String> afterAuthorNote = const [],
    Map<String, List<String>> outlets = const {},
  }) : before = List.unmodifiable(before),
       after = List.unmodifiable(after),
       examplesTop = List.unmodifiable(examplesTop),
       examplesBottom = List.unmodifiable(examplesBottom),
       atDepth = List.unmodifiable(atDepth),
       beforeAuthorNote = List.unmodifiable(beforeAuthorNote),
       afterAuthorNote = List.unmodifiable(afterAuthorNote),
       outlets = Map.unmodifiable({
         for (final outlet in outlets.entries)
           outlet.key: List<String>.unmodifiable(outlet.value),
       });

  const ActivatedLore.none()
    : before = const [],
      after = const [],
      examplesTop = const [],
      examplesBottom = const [],
      atDepth = const [],
      beforeAuthorNote = const [],
      afterAuthorNote = const [],
      outlets = const {};

  final List<String> before;
  final List<String> after;
  final List<String> examplesTop;
  final List<String> examplesBottom;
  final List<LoreAtDepth> atDepth;

  /// These follow the session author's note's enabled state, depth and role.
  final List<String> beforeAuthorNote;
  final List<String> afterAuthorNote;

  /// Never injected directly; only a matching outlet macro reads these texts.
  final Map<String, List<String>> outlets;

  Map<String, String> get outletValues => {
    for (final outlet in outlets.entries) outlet.key: outlet.value.join('\n'),
  };

  bool get isEmpty =>
      before.isEmpty &&
      after.isEmpty &&
      examplesTop.isEmpty &&
      examplesBottom.isEmpty &&
      atDepth.isEmpty &&
      beforeAuthorNote.isEmpty &&
      afterAuthorNote.isEmpty &&
      outlets.isEmpty;
}
