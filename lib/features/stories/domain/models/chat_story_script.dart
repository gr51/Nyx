// 定义当前会话的剧情大纲与分幕节拍剧本模型及提示词装配。
import 'package:nyx/domain/models/prompt_role.dart';

final class StoryBeat {
  const StoryBeat({
    required this.id,
    required this.title,
    this.goal = '',
    this.done = false,
  });

  static const maxIdLength = 64;
  static const maxTitleLength = 120;
  static const maxGoalLength = 1000;

  final String id;
  final String title;
  final String goal;
  final bool done;

  bool get valid =>
      id.isNotEmpty &&
      id.length <= maxIdLength &&
      id == id.trim() &&
      !id.contains(RegExp(r'[\x00-\x1f\x7f]')) &&
      title.length <= maxTitleLength &&
      !title.contains('\u0000') &&
      goal.length <= maxGoalLength &&
      !goal.contains('\u0000') &&
      (title.trim().isNotEmpty || goal.trim().isNotEmpty);

  StoryBeat copyWith({String? title, String? goal, bool? done}) => StoryBeat(
    id: id,
    title: title ?? this.title,
    goal: goal ?? this.goal,
    done: done ?? this.done,
  );

  @override
  bool operator ==(Object other) =>
      other is StoryBeat &&
      id == other.id &&
      title == other.title &&
      goal == other.goal &&
      done == other.done;

  @override
  int get hashCode => Object.hash(id, title, goal, done);
}

final class ChatStoryScript {
  ChatStoryScript({
    this.enabled = false,
    this.outline = '',
    List<StoryBeat> beats = const [],
    this.currentBeatId,
    this.depth = defaultDepth,
    this.role = PromptRole.system,
  }) : beats = List<StoryBeat>.unmodifiable(beats);

  const ChatStoryScript.empty()
    : enabled = false,
      outline = '',
      beats = const [],
      currentBeatId = null,
      depth = defaultDepth,
      role = PromptRole.system;

  static const defaultDepth = 2;
  static const maxOutlineLength = 4096;
  static const maxBeats = 64;
  static const maxDepth = 999;

  final bool enabled;
  final String outline;
  final List<StoryBeat> beats;
  final String? currentBeatId;
  final int depth;
  final PromptRole role;

  bool get isDefault =>
      !enabled &&
      outline.isEmpty &&
      beats.isEmpty &&
      currentBeatId == null &&
      depth == defaultDepth &&
      role == PromptRole.system;

  bool get hasContent => outline.trim().isNotEmpty || beats.isNotEmpty;

  bool get isActive => enabled && valid && hasContent;

  bool get valid {
    if (outline.length > maxOutlineLength ||
        outline.contains('\u0000') ||
        beats.length > maxBeats ||
        depth < 0 ||
        depth > maxDepth) {
      return false;
    }
    final ids = <String>{};
    for (final beat in beats) {
      if (!beat.valid || !ids.add(beat.id)) return false;
    }
    if (currentBeatId != null && !ids.contains(currentBeatId)) {
      return false;
    }
    return true;
  }

  /// 当前生效的分幕索引：优先使用显式指定且未完成的幕，其次取首个未完成幕。
  int? get currentBeatIndex {
    if (beats.isEmpty) return null;
    if (currentBeatId != null) {
      final explicit = beats.indexWhere((beat) => beat.id == currentBeatId);
      if (explicit >= 0 && !beats[explicit].done) return explicit;
    }
    final firstOpen = beats.indexWhere((beat) => !beat.done);
    return firstOpen >= 0 ? firstOpen : null;
  }

  StoryBeat? get currentBeat {
    final index = currentBeatIndex;
    return index == null ? null : beats[index];
  }

  /// 当前幕之后的下一未完成幕（先向后查找，再回绕到前面未完成幕），与推进逻辑一致。
  StoryBeat? get nextBeat {
    final index = currentBeatIndex;
    if (index == null) return null;
    for (var i = index + 1; i < beats.length; i++) {
      if (!beats[i].done) return beats[i];
    }
    for (var i = 0; i < index; i++) {
      if (!beats[i].done) return beats[i];
    }
    return null;
  }

  int get completedCount => beats.where((beat) => beat.done).length;

  String get summaryLabel {
    if (!enabled) return '未启用';
    if (beats.isEmpty) return outline.trim().isEmpty ? '未启用' : '已启用';
    final current = currentBeatIndex;
    if (current == null) return '已完结 (${beats.length} 幕)';
    return '第 ${current + 1}/${beats.length} 幕';
  }

  /// 将当前剧情大纲、已完成回顾、当前幕目标与下一幕预告组装为提示词文本。
  String? buildPromptText({String Function(String text)? expand}) {
    if (!isActive) return null;
    String render(String value) =>
        (expand == null ? value : expand(value)).trim();

    final lines = <String>['【剧情剧本指导】'];
    final renderedOutline = render(outline);
    if (renderedOutline.isNotEmpty) {
      lines.add('总体大纲：$renderedOutline');
    }

    final completed = [
      for (final beat in beats)
        if (beat.done) render(beat.title.isNotEmpty ? beat.title : beat.goal),
    ].where((text) => text.isNotEmpty).toList();
    if (completed.isNotEmpty) {
      final recentCompleted = completed.length > 5
          ? completed.sublist(completed.length - 5)
          : completed;
      lines.add('已完成幕：${recentCompleted.join(' -> ')}');
    }

    final currentIndex = currentBeatIndex;
    if (currentIndex != null) {
      final beat = beats[currentIndex];
      final title = render(beat.title);
      final goal = render(beat.goal);
      lines.add(
        title.isEmpty
            ? '当前幕（第 ${currentIndex + 1}/${beats.length} 幕）'
            : '当前幕（第 ${currentIndex + 1}/${beats.length} 幕）：$title',
      );
      if (goal.isNotEmpty) {
        lines.add('本幕目标：$goal');
      }
      final next = nextBeat;
      if (next != null) {
        final nextTitle = render(next.title);
        final nextGoal = render(next.goal);
        final preview = [
          if (nextTitle.isNotEmpty) nextTitle,
          if (nextGoal.isNotEmpty) nextGoal,
        ].join('：');
        if (preview.isNotEmpty) {
          lines.add('下一幕预告：$preview');
        }
      }
    } else if (beats.isNotEmpty) {
      lines.add('全部预设分幕已完成，请自然延续收尾或自由展开后续剧情。');
    }

    if (lines.length <= 1) return null;
    lines.add(
      currentIndex != null
          ? '请自然推进当前幕的剧情目标，保持角色一致，不要生硬跳戏或替用户决定行动。'
          : '请结合以上剧情大纲自然推进故事发展，保持角色一致，不要生硬跳戏或替用户决定行动。',
    );
    return lines.join('\n');
  }

  @override
  bool operator ==(Object other) =>
      other is ChatStoryScript &&
      enabled == other.enabled &&
      outline == other.outline &&
      _beatsEqual(beats, other.beats) &&
      currentBeatId == other.currentBeatId &&
      depth == other.depth &&
      role == other.role;

  static bool _beatsEqual(List<StoryBeat> left, List<StoryBeat> right) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (left[i] != right[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    enabled,
    outline,
    Object.hashAll(beats),
    currentBeatId,
    depth,
    role,
  );
}
