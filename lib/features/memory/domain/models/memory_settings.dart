// 定义受限的全局短期与长期记忆策略及其提示词注入参数。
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
      capacity >= 0 &&
      capacity <= maxCapacity &&
      injectionDepth >= 0 &&
      injectionDepth <= maxDepth &&
      utf8.encode(summaryPrompt).length <= maxSummaryPromptBytes;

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
