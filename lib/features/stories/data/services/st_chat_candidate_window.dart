// 描述冻结消息候选窗口与 JSONL 源候选的精确位置关系，不以正文识别候选。
import '../../domain/models/chat_candidate_identity.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_transfer_failure.dart';
import '../models/st_chat_document.dart';
import 'st_chat_archive.dart';
import 'st_chat_wire_value.dart';

/// 绑定本地稳定候选与源槽；源窗口之外的候选由原始 JSONL 归档保留。
final class StChatCandidateWindow {
  StChatCandidateWindow.fromRow(StChatMessage row) {
    // DTO swipes synthesizes [mes] for convenience; that is not a source slot.
    final hasWireSwipes = row.fields['swipes'] is List;
    final raw = hasWireSwipes ? row.swipes : const <String>[];
    final selectedSource = row.selectedSwipeIndex;
    hasSourceSelection = hasWireSwipes && selectedSource < raw.length;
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
    _hasArchivedAuxiliaryTail = (row.variables?.length ?? 0) > sourceCount ||
        (row.swipeInfo?.length ?? 0) > sourceCount;
  }

  late final bool hasSourceSelection;
  late final int sourceCount;
  late final List<int> sourceIndices;
  late final List<String> texts;
  late final int selected;
  late final List<Map<String, Object?>> variables;
  late final List<Map<String, Object?>> info;
  late final bool _hasArchivedAuxiliaryTail;

  /// 按稳定候选身份把本地顺序映射回源槽；删除或重排不依赖正文猜测。
  List<int> checkedSourceOrder(
    ChatMessageRecord message,
    Map<String, Object?> archive,
  ) {
    final origin = StChatArchive.candidateOrigin(message.id, archive);
    final expected = ChatCandidateIdentity.resolve(
      messageId: origin, count: sourceCount == 0 ? 1 : sourceCount,
    );
    final sourceById = <String, int>{
      for (final source in sourceIndices)
        expected[source]: source,
    };
    final current = message.candidateIds;
    if (!hasSourceSelection && (current.length != 1 ||
        current.first != expected.first)) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    final result = <int>[];
    final used = <int>{};
    var appended = 0;
    if (hasSourceSelection && current.length < sourceIndices.length) {
      // A shorter local list is an explicit deletion only when stable IDs
      // identify every retained source slot.
      if (current.isEmpty) {
        throw const ChatTransferFailure(ChatTransferIssue.unsupported);
      }
    }
    for (final id in current) {
      final source = sourceById[id];
      if (source != null) {
        if (!sourceIndices.contains(source) || !used.add(source)) {
          throw const ChatTransferFailure(ChatTransferIssue.unsupported);
        }
        result.add(source);
      } else if (hasSourceSelection && StChatArchive.isFreshCandidateId(id)) {
        result.add(sourceCount + appended++);
      } else {
        throw const ChatTransferFailure(ChatTransferIssue.unsupported);
      }
    }
    if (_hasArchivedAuxiliaryTail && appended > 0) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    if (sourceCount + appended > StChatWireLimits.maxSwipes) {
      throw const ChatTransferFailure(ChatTransferIssue.tooLarge);
    }
    return result;
  }

  /// Stable IDs follow source slots, including candidates outside the frozen window.
  List<String> candidateIds(String origin) {
    final count = sourceCount == 0 ? 1 : sourceCount;
    final all = ChatCandidateIdentity.resolve(messageId: origin, count: count);
    return List<String>.unmodifiable([
      for (final source in sourceIndices) all[source],
    ]);
  }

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

  /// 按位置提交的窗口编辑必须沿用原槽顺序；不根据正文推断排列。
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
