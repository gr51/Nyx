// 通用舞台指令解析器：识别 [[stage:bg=...;sprite=...;expr=...;camera=...;bgm=...;sfx=...;transition=...;focus=...]]。
import '../models/stage_action.dart';

abstract final class StageActionParser {
  static final _stageDirectivePattern = RegExp(
    r'\[\[stage:([^\]]+)\]\]',
    caseSensitive: false,
  );

  /// 从回复正文中提取按出现顺序排列的舞台动作。
  static List<StageAction> parse(String text) {
    if (!text.contains('[[')) return const [];
    final actions = <StageAction>[];
    for (final match in _stageDirectivePattern.allMatches(text)) {
      final body = match.group(1)?.trim() ?? '';
      if (body.isEmpty) continue;
      for (final segment in body.split(RegExp(r'[;,]'))) {
        final trimmed = segment.trim();
        if (trimmed.isEmpty) continue;
        final sep = trimmed.indexOf('=');
        if (sep <= 0) continue;
        final rawKey = trimmed.substring(0, sep).trim().toLowerCase();
        final value = trimmed.substring(sep + 1).trim();
        final kind = _mapKind(rawKey);
        if (kind == null) continue;
        actions.add(StageAction(kind: kind, target: rawKey, value: value));
      }
    }
    return List<StageAction>.unmodifiable(actions);
  }

  /// 将文本中的舞台控制标签清理掉，避免泄露到界面正文。
  static String stripDirectives(String text) {
    if (!text.contains('[[') || !_stageDirectivePattern.hasMatch(text)) {
      return text;
    }
    return text.replaceAll(_stageDirectivePattern, '').trim();
  }

  /// 直接把文本中的所有舞台动作应用到给定基础快照。
  static StageSnapshot applyFromText(
    String text, {
    StageSnapshot base = const StageSnapshot.initial(),
  }) {
    final actions = parse(text);
    if (actions.isEmpty) return base;
    return base.apply(actions);
  }

  static StageActionKind? _mapKind(String key) => switch (key) {
    'bg' || 'background' || 'scene' => StageActionKind.background,
    'sprite' || 'char' || 'character' => StageActionKind.sprite,
    'expr' || 'expression' || 'mood' => StageActionKind.expression,
    'camera' || 'cam' => StageActionKind.camera,
    'bgm' || 'music' => StageActionKind.bgm,
    'sfx' || 'sound' => StageActionKind.sfx,
    'transition' || 'fx' => StageActionKind.transition,
    'focus' || 'speaker' => StageActionKind.speakerFocus,
    _ => null,
  };
}
