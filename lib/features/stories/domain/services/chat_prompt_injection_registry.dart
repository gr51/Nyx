// 将有界提示注入绑定到明确目标轮，原子替换并在生成接受后消费一次性条目。
import '../models/chat_failure.dart';
import '../models/chat_generation_request.dart';
import 'chat_generation_prompt_planner.dart';

final class ChatPromptInjectionRegistry {
  static const maxTargets = 32;
  final Map<String, Map<String, ChatPromptInjection>> _targets = {};
  final Map<String, Map<String, int>> _priorities = {};
  final Map<String, Map<String, int>> _versions = {};
  final _snapshots = Expando<({String target, Map<String, int> versions})>();
  int _version = 0;

  /// Same id replaces its previous value without changing its position.
  /// A rejected batch changes nothing.
  void inject(String targetTurnId, List<ChatPromptInjection> values, {
    Map<String, int> priorities = const {},
  }) {
    ChatGenerationPromptPlanner.validateId(targetTurnId);
    if (values.length > ChatGenerationPromptPlanner.maxItems ||
        (!_targets.containsKey(targetTurnId) && _targets.length >= maxTargets)) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    final next = {...?_targets[targetTurnId]};
    if (priorities.keys.any((id) => !values.any((value) => value.id == id))) {
      throw const ChatFailure(ChatFailureKind.request);
    }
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
      final ordering = _priorities.putIfAbsent(targetTurnId, () => {});
      final versions = _versions.putIfAbsent(targetTurnId, () => {});
      for (final value in values) {
        ordering[value.id] = priorities[value.id] ?? ordering[value.id] ?? 0;
        versions[value.id] = ++_version;
      }
    }
  }

  bool uninject(String targetTurnId, String id) {
    ChatGenerationPromptPlanner.validateId(targetTurnId);
    ChatGenerationPromptPlanner.validateId(id);
    final target = _targets[targetTurnId];
    final removed = target?.remove(id) != null;
    _priorities[targetTurnId]?.remove(id);
    _versions[targetTurnId]?.remove(id);
    if (target?.isEmpty ?? false) {
      clearTarget(targetTurnId);
    }
    return removed;
  }

  List<ChatPromptInjection> snapshot(String targetTurnId) {
    ChatGenerationPromptPlanner.validateId(targetTurnId);
    final entries = (_targets[targetTurnId]?.values ?? const []).indexed.toList();
    final priorities = _priorities[targetTurnId] ?? const <String, int>{};
    // 数值较小的优先；同优先级保持最初注册顺序，位置和深度仍由规划器处理。
    entries.sort((a, b) {
      final order = (priorities[a.$2.id] ?? 0).compareTo(priorities[b.$2.id] ?? 0);
      return order == 0 ? a.$1.compareTo(b.$1) : order;
    });
    final snapshot = List<ChatPromptInjection>.unmodifiable(
      entries.map((entry) => entry.$2),
    );
    _snapshots[snapshot] = (
      target: targetTurnId,
      versions: Map.unmodifiable(_versions[targetTurnId] ?? const {}),
    );
    return snapshot;
  }

  /// Only consumes the accepted snapshot, leaving later replacements intact.
  void consume(String targetTurnId, List<ChatPromptInjection> accepted) {
    ChatGenerationPromptPlanner.validateId(targetTurnId);
    if (accepted.length > ChatGenerationPromptPlanner.maxItems) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    final target = _targets[targetTurnId];
    final receipt = _snapshots[accepted];
    if (target == null || receipt == null || receipt.target != targetTurnId) {
      return;
    }
    for (final value in accepted) {
      if (value.once && identical(target[value.id], value) &&
          receipt.versions[value.id] == _versions[targetTurnId]?[value.id]) {
        target.remove(value.id);
        _priorities[targetTurnId]?.remove(value.id);
        _versions[targetTurnId]?.remove(value.id);
      }
    }
    if (target.isEmpty) {
      clearTarget(targetTurnId);
    }
  }

  void clearTarget(String targetTurnId) {
    ChatGenerationPromptPlanner.validateId(targetTurnId);
    _targets.remove(targetTurnId);
    _priorities.remove(targetTurnId);
    _versions.remove(targetTurnId);
  }

  void clear() {
    _targets.clear();
    _priorities.clear();
    _versions.clear();
  }
}
