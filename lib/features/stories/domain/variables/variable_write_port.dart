// 声明变量写穿操作及异步持久化边界，由既有文档所有者实现校验、去重和 CAS。
import '../models/chat_session_failure.dart';
import 'variable_address.dart';
import 'variable_values.dart';

final class VariableWriteOperation {
  VariableWriteOperation({
    required this.opId,
    required this.address,
    required this.values,
  }) {
    if (opId.length > maxOpIdLength) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    if (opId.isEmpty || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(opId)) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
  }

  static const maxOpIdLength = 128;

  final String opId;
  final VariableAddress address;
  final VariableValues values;

  @override
  String toString() => 'VariableWriteOperation(<redacted>)';
}

/// The document owner atomically validates the stable address, checks the
/// revision, replaces the table, persists and remembers opId before replying.
/// Return expectedRevision + 1 after durability, or null for a conflict (also
/// for a deleted message/nonexistent swipe). Duplicate opIds must never apply
/// twice. Other failures throw a redacted ChatSessionFailure. This is a port,
/// not a second session store; no document format is defined here.
abstract interface class VariableWritePort {
  Future<int?> write({
    required int expectedRevision,
    required VariableWriteOperation operation,
  });
}
