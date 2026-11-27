// 定义全局记忆默认值与只包含长期记忆注入参数的会话快照。
import 'dart:convert';

import 'package:nyx/domain/models/prompt_role.dart';

final class MemorySettings {
  const MemorySettings({
    this.shortTermLimit = 20,
    this.longTermEnabled = false,
    this.capacity = 4096,
    this.injectionDepth = 4,
    this.injectionRole = PromptRole.system,
    this.summaryPrompt = '请根据以下对话更新长期记忆：\n{{conversation}}',
  });
  static const maxShortTermLimit = 200;
  static const maxCapacity = 64 * 1024;
  static const maxDepth = 1024;
  static const maxSummaryPromptBytes = 64 * 1024;
  final int shortTermLimit;
  final bool longTermEnabled;
  final int capacity;
  final int injectionDepth;
  final PromptRole injectionRole;
  final String summaryPrompt;

  bool get isValid =>
      shortTermLimit >= 0 &&
      shortTermLimit <= maxShortTermLimit &&
      _validInjectionBounds(capacity, injectionDepth) &&
      utf8.encode(summaryPrompt).length <= maxSummaryPromptBytes;

  MemoryInjectionSettings get injectionSettings => MemoryInjectionSettings(
    longTermEnabled: longTermEnabled,
    capacity: capacity,
    injectionDepth: injectionDepth,
    injectionRole: injectionRole,
  );

  MemorySettings copyWith({
    int? shortTermLimit,
    bool? longTermEnabled,
    int? capacity,
    int? injectionDepth,
    PromptRole? injectionRole,
    String? summaryPrompt,
  }) => MemorySettings(
    shortTermLimit: shortTermLimit ?? this.shortTermLimit,
    longTermEnabled: longTermEnabled ?? this.longTermEnabled,
    capacity: capacity ?? this.capacity,
    injectionDepth: injectionDepth ?? this.injectionDepth,
    injectionRole: injectionRole ?? this.injectionRole,
    summaryPrompt: summaryPrompt ?? this.summaryPrompt,
  );
}

/// 会话覆盖时固定这四项；短期保留轮次和摘要指令不属于会话快照。
final class MemoryInjectionSettings {
  const MemoryInjectionSettings({
    required this.longTermEnabled,
    required this.capacity,
    required this.injectionDepth,
    required this.injectionRole,
  });

  final bool longTermEnabled;
  final int capacity;
  final int injectionDepth;
  final PromptRole injectionRole;

  bool get isValid => _validInjectionBounds(capacity, injectionDepth);

  MemorySettings toMemorySettings() => MemorySettings(
    longTermEnabled: longTermEnabled,
    capacity: capacity,
    injectionDepth: injectionDepth,
    injectionRole: injectionRole,
  );
}

bool _validInjectionBounds(int capacity, int depth) =>
    capacity >= 0 &&
    capacity <= MemorySettings.maxCapacity &&
    depth >= 0 &&
    depth <= MemorySettings.maxDepth;
