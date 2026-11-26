// 描述按会话隔离、有启用状态和来源回合范围的长期记忆条目。
import 'dart:convert';

final class MemoryEntry {
  const MemoryEntry({
    required this.id,
    required this.content,
    required this.createdAt,
    this.enabled = true,
    this.turnRange,
  });

  static const maxIdLength = 128;
  static const maxContentBytes = 64 * 1024;
  static const maxTurnIdLength = 256;
  final String id;
  final String content;
  final DateTime createdAt;
  final bool enabled;
  final ({String from, String to})? turnRange;

  bool get isValid {
    if (id.isEmpty ||
        id.length > maxIdLength ||
        id != id.trim() ||
        id.contains(RegExp(r'[\\/\x00-\x1f\x7f]')) ||
        utf8.encode(content).length > maxContentBytes) {
      return false;
    }
    final range = turnRange;
    if (range == null) {
      return true;
    }
    return _validTurnId(range.from) && _validTurnId(range.to);
  }

  MemoryEntry copyWith({
    String? content,
    DateTime? createdAt,
    bool? enabled,
    ({String from, String to})? turnRange,
  }) => MemoryEntry(
    id: id,
    content: content ?? this.content,
    createdAt: createdAt ?? this.createdAt,
    enabled: enabled ?? this.enabled,
    turnRange: turnRange ?? this.turnRange,
  );
}

bool _validTurnId(String value) =>
    value.isNotEmpty &&
    value.length <= MemoryEntry.maxTurnIdLength &&
    !value.contains(RegExp(r'[\x00-\x1f\x7f]'));
