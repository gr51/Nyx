// 将启用的长期记忆按固定优先、新近其次的顺序在 UTF-8 容量内截取为深度提示词备注。
import 'dart:convert';

import 'package:nyx/features/stories/domain/services/chat_prompt_parts.dart'
    show DepthNote;

import '../models/memory_entry.dart';
import '../models/memory_settings.dart';

final class MemoryInjector {
  const MemoryInjector();

  static const maxEntries = 4096;

  DepthNote? build(MemorySettings settings, List<MemoryEntry> entries) {
    if (!settings.isValid ||
        !settings.longTermEnabled ||
        settings.capacity <= 0 ||
        entries.length > maxEntries) {
      return null;
    }
    final ranked =
        entries.indexed
            .where(
              (item) =>
                  item.$2.isValid &&
                  item.$2.enabled &&
                  item.$2.content.trim().isNotEmpty,
            )
            .toList()
          ..sort((left, right) {
            if (left.$2.pinned != right.$2.pinned) {
              return left.$2.pinned ? -1 : 1;
            }
            final byDate = right.$2.createdAt.compareTo(left.$2.createdAt);
            return byDate != 0 ? byDate : right.$1.compareTo(left.$1);
          });
    final parts = <String>[];
    final includedIds = <String>{};
    var used = 0;
    for (final item in ranked) {
      final entry = item.$2;
      if (!includedIds.add(entry.id)) {
        continue;
      }
      final text = entry.content.trim();
      final separatorBytes = parts.isEmpty ? 0 : 1;
      final allowance = settings.capacity - used - separatorBytes;
      if (allowance <= 0) {
        break;
      }
      final bytes = utf8.encode(text);
      final take = bytes.length <= allowance
          ? bytes
          : bytes.sublist(0, _safeUtf8End(bytes, allowance));
      if (take.isEmpty) {
        break;
      }
      parts.add(utf8.decode(take));
      used += take.length + separatorBytes;
      if (take.length < bytes.length) break;
    }
    if (parts.isEmpty) {
      return null;
    }
    return (
      depth: settings.injectionDepth,
      order: 90,
      role: settings.injectionRole,
      text: parts.reversed.join('\n'),
    );
  }

  int _safeUtf8End(List<int> bytes, int limit) {
    var end = limit.clamp(0, bytes.length);
    if (end == bytes.length) {
      return end;
    }
    while (end > 0 && (bytes[end] & 0xc0) == 0x80) {
      end--;
    }
    return end;
  }
}
