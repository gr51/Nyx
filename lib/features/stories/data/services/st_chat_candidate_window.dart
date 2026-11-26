// 描述冻结消息候选窗口与 JSONL 源候选的精确位置关系，不以正文识别候选。
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_transfer_failure.dart';
import '../models/st_chat_document.dart';

/// This is an archival window, not an API exposing all 128 editable candidates.
/// The v17 owner must add stable candidate IDs before deletion/reordering can
/// preserve identity. Existing slot edits and append-only growth are supported.
final class StChatCandidateWindow {
  StChatCandidateWindow.fromRow(StChatMessage row) {
    // DTO swipes synthesizes [mes] for convenience; that is not a source slot.
    final raw = row.fields['swipes'] == null ? const <String>[] : row.swipes;
    final selectedSource = row.selectedSwipeIndex;
    hasSourceSelection = selectedSource < raw.length;
    sourceCount = raw.length;
    final start = hasSourceSelection && selectedSource >= ChatMessageRecord.maxSwipes
        ? selectedSource - ChatMessageRecord.maxSwipes + 1 : 0;
    final end = (start + ChatMessageRecord.maxSwipes).clamp(0, raw.length);
    sourceIndices = List<int>.unmodifiable(hasSourceSelection
        ? [for (var index = start; index < end; index++) index]
        : [selectedSource]);
    selected = hasSourceSelection ? selectedSource - start : 0;
    texts = List<String>.unmodifiable([
      for (var index = 0; index < sourceIndices.length; index++)
        index == selected ? row.text : raw[sourceIndices[index]],
    ]);
    List<Map<String, Object?>> slots(List<Object?>? values) =>
        List<Map<String, Object?>>.unmodifiable([
      for (final index in sourceIndices)
        if (values != null && index < values.length && values[index] is Map<String, Object?>)
          values[index]! as Map<String, Object?>
        else
          const <String, Object?>{},
    ]);
    variables = slots(row.variables);
    info = slots(row.swipeInfo);
  }

  late final bool hasSourceSelection;
  late final int sourceCount;
  late final List<int> sourceIndices;
  late final List<String> texts;
  late final int selected;
  late final List<Map<String, Object?>> variables;
  late final List<Map<String, Object?>> info;

  /// A synthetic mes-only slot has no existing source candidate: return null.
  int? sourceIndex(int windowIndex) => !hasSourceSelection || windowIndex < 0 ||
      windowIndex >= sourceIndices.length ? null : sourceIndices[windowIndex];

  /// Null means outside the current window, including valid archived slots.
  int? windowIndex(int sourceIndex) {
    if (!hasSourceSelection) {
      return null;
    }
    final index = sourceIndices.indexOf(sourceIndex);
    return index < 0 ? null : index;
  }

  /// Internal merge target, including a mes-only synthetic position and
  /// append-only window growth. Public sourceIndex reports existing slots only.
  int mappedSourceIndex(int windowIndex) {
    if (windowIndex < 0 || windowIndex >= ChatMessageRecord.maxSwipes) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    return windowIndex < sourceIndices.length ? sourceIndices[windowIndex] :
        sourceCount + windowIndex - sourceIndices.length;
  }

  int? mappedWindowIndex(int sourceIndex) {
    final existing = sourceIndices.indexOf(sourceIndex);
    if (existing >= 0) {
      return existing;
    }
    final added = sourceIndex - sourceCount + sourceIndices.length;
    return hasSourceSelection && sourceIndex >= sourceCount &&
        added < ChatMessageRecord.maxSwipes ? added : null;
  }

  /// API owners must keep these positional handles with an edit request. A
  /// different order or a deleted handle requires v17 stable candidate IDs.
  /// Text is never consulted to infer an identity or detect a permutation.
  void requireUnchangedOrder(List<int> sourceOrder) {
    if (sourceOrder.length != sourceIndices.length) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    for (var index = 0; index < sourceOrder.length; index++) {
      if (sourceOrder[index] != sourceIndices[index]) {
        throw const ChatTransferFailure(ChatTransferIssue.unsupported);
      }
    }
  }

  @override
  String toString() => 'StChatCandidateWindow(<redacted>)';
}
