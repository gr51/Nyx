// 表示世界书为一次请求给出的正文：按位置分好，等待编排进请求。
import 'package:nyx/domain/models/prompt_role.dart';

/// Text for one depth and role inside the conversation.
typedef LoreAtDepth = ({int depth, PromptRole role, String text});

/// What the worldbooks in effect add to one request. Every list is in the
/// order its texts are to be sent.
final class ActivatedLore {
  ActivatedLore({
    List<String> before = const [],
    List<String> after = const [],
    List<String> examplesTop = const [],
    List<String> examplesBottom = const [],
    List<LoreAtDepth> atDepth = const [],
  }) : before = List.unmodifiable(before),
       after = List.unmodifiable(after),
       examplesTop = List.unmodifiable(examplesTop),
       examplesBottom = List.unmodifiable(examplesBottom),
       atDepth = List.unmodifiable(atDepth);

  const ActivatedLore.none()
    : before = const [],
      after = const [],
      examplesTop = const [],
      examplesBottom = const [],
      atDepth = const [];

  /// Ahead of the character's definition, and behind it.
  final List<String> before;
  final List<String> after;

  /// Sample dialogue ahead of the card's own examples, and behind them.
  final List<String> examplesTop;
  final List<String> examplesBottom;
  final List<LoreAtDepth> atDepth;

  bool get isEmpty =>
      before.isEmpty &&
      after.isEmpty &&
      examplesTop.isEmpty &&
      examplesBottom.isEmpty &&
      atDepth.isEmpty;
}
