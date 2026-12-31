// 为请求预览提供固定捕获时间和独立随机源，不消耗真实发送上下文。
import 'dart:math';

import 'package:nyx/domain/models/macro_context.dart';

final class ChatPromptDryRun {
  ChatPromptDryRun(MacroContext source) {
    final captured = source.now();
    macros = MacroContext(
      charName: source.charName,
      userName: source.userName,
      values: source.values,
      now: () => captured,
      random: Random(0),
      stableSeed: source.stableSeed,
      repeatable: source.repeatable,
    );
  }
  late final MacroContext macros;
  final Random worldbookRandom = Random(0);
}
