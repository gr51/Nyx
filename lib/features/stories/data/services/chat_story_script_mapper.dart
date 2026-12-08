// 严格编解码当前会话的剧情剧本；默认空配置时省略键，不破坏旧会话文档。
import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/chat_session_failure.dart';
import '../../domain/models/chat_story_script.dart';

abstract final class ChatStoryScriptMapper {
  static const key = 'storyScript';

  static const _rootKeys = {
    'enabled',
    'outline',
    'beats',
    'currentBeatId',
    'depth',
    'role',
  };
  static const _beatKeys = {'id', 'title', 'goal', 'done'};

  static Map<String, Object?>? encode(ChatStoryScript script) {
    if (!script.valid) _invalid();
    if (script.isDefault) return null;
    return {
      'enabled': script.enabled,
      'outline': script.outline,
      'beats': [
        for (final beat in script.beats)
          {
            'id': beat.id,
            'title': beat.title,
            'goal': beat.goal,
            'done': beat.done,
          },
      ],
      'currentBeatId': script.currentBeatId,
      'depth': script.depth,
      'role': script.role.name,
    };
  }

  static ChatStoryScript read(Object? value) {
    if (value is! Map<String, Object?> ||
        value.length != _rootKeys.length ||
        !_rootKeys.every(value.containsKey)) {
      _invalid();
    }
    final enabled = value['enabled'];
    final outline = value['outline'];
    final rawBeats = value['beats'];
    final currentBeatId = value['currentBeatId'];
    final depth = value['depth'];
    final roleName = value['role'];
    if (enabled is! bool ||
        outline is! String ||
        rawBeats is! List ||
        currentBeatId is! String? ||
        depth is! int ||
        roleName is! String) {
      _invalid();
    }
    if (outline.length > ChatStoryScript.maxOutlineLength ||
        rawBeats.length > ChatStoryScript.maxBeats) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    final beats = <StoryBeat>[];
    for (final item in rawBeats) {
      if (item is! Map<String, Object?> ||
          item.length != _beatKeys.length ||
          !_beatKeys.every(item.containsKey)) {
        _invalid();
      }
      final id = item['id'];
      final title = item['title'];
      final goal = item['goal'];
      final done = item['done'];
      if (id is! String ||
          title is! String ||
          goal is! String ||
          done is! bool) {
        _invalid();
      }
      if (title.length > StoryBeat.maxTitleLength ||
          goal.length > StoryBeat.maxGoalLength) {
        throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
      }
      final beat = StoryBeat(id: id, title: title, goal: goal, done: done);
      if (!beat.valid) _invalid();
      beats.add(beat);
    }
    for (final role in PromptRole.values) {
      if (role.name != roleName) continue;
      final script = ChatStoryScript(
        enabled: enabled,
        outline: outline,
        beats: beats,
        currentBeatId: currentBeatId,
        depth: depth,
        role: role,
      );
      if (!script.valid) _invalid();
      return script;
    }
    _invalid();
  }

  static Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
}
