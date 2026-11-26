// 将有界提示注入绑定到明确目标轮，原子替换并在生成接受后消费一次性条目。
import '../models/chat_failure.dart';
import '../models/chat_generation_request.dart';
import 'chat_generation_prompt_planner.dart';

final class ChatPromptInjectionRegistry {
  static const maxTargets = 32;
  final Map<String, Map<String, ChatPromptInjection>> _targets = {};

  /// Same id replaces its previous value without changing its position.
  /// A rejected batch changes nothing.
  void inject(String targetTurnId, List<ChatPromptInjection> values) {
    ChatGenerationPromptPlanner.validateId(targetTurnId);
    if (values.length > ChatGenerationPromptPlanner.maxItems ||
        (!_targets.containsKey(targetTurnId) && _targets.length >= maxTargets)) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    final next = {...?_targets[targetTurnId]};
    for (final value in values) {
      ChatGenerationPromptPlanner.validateInjection(value);
      next[value.id] = value;
    }
    if (next.length > ChatGenerationPromptPlanner.maxItems) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    var bytes = 0;
    for (final entry in _targets.entries) {
      if (entry.key != targetTurnId) {
        for (final value in entry.value.values) {
          bytes += ChatGenerationPromptPlanner.contentBytes(value.content);
        }
      }
    }
    for (final value in next.values) {
      bytes += ChatGenerationPromptPlanner.contentBytes(value.content);
    }
    if (bytes > ChatGenerationPromptPlanner.maxTotalBytes) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    if (next.isNotEmpty) {
      _targets[targetTurnId] = next;
    }
  }

  bool uninject(String targetTurnId, String id) {
    ChatGenerationPromptPlanner.validateId(targetTurnId);
    ChatGenerationPromptPlanner.validateId(id);
    final target = _targets[targetTurnId];
    final removed = target?.remove(id) != null;
    if (target?.isEmpty ?? false) {
      _targets.remove(targetTurnId);
    }
    return removed;
  }

  List<ChatPromptInjection> snapshot(String targetTurnId) {
    ChatGenerationPromptPlanner.validateId(targetTurnId);
    return List.unmodifiable(_targets[targetTurnId]?.values ?? const []);
  }

  /// Only consumes the accepted snapshot, leaving later replacements intact.
  void consume(String targetTurnId, List<ChatPromptInjection> accepted) {
    ChatGenerationPromptPlanner.validateId(targetTurnId);
    if (accepted.length > ChatGenerationPromptPlanner.maxItems) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    final target = _targets[targetTurnId];
    if (target == null) {
      return;
    }
    for (final value in accepted) {
      if (value.once && identical(target[value.id], value)) {
        target.remove(value.id);
      }
    }
    if (target.isEmpty) {
      _targets.remove(targetTurnId);
    }
  }

  void clearTarget(String targetTurnId) {
    ChatGenerationPromptPlanner.validateId(targetTurnId);
    _targets.remove(targetTurnId);
  }

  void clear() => _targets.clear();
}
