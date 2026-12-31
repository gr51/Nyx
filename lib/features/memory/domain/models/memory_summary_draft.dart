// 定义尚未保存的会话摘要、真实来源回合及其仅限当前页面的操作。
import 'memory_entry.dart';

final class MemorySummaryDraft {
  const MemorySummaryDraft({
    required this.content,
    required this.turnRange,
    required this.firstTurn,
    required this.lastTurn,
  });

  final String content;
  final ({String from, String to}) turnRange;
  final int firstTurn;
  final int lastTurn;
}

enum MemorySummaryIssue implements Exception {
  settingsUnavailable,
  noTurns,
  disabledByLimit,
  contextTooSmall,
}

typedef StartMemorySummary = MemorySummaryOperation? Function();

final class MemorySummaryOperation {
  const MemorySummaryOperation({
    required this.result,
    required this.cancel,
    required this.saveEntries,
  });

  final Future<MemorySummaryDraft?> result;
  final void Function() cancel;

  /// 仅在摘要来源仍属于当前会话时接受写入；存储失败由调用方呈现。
  final Future<bool> Function(List<MemoryEntry>) saveEntries;
}
