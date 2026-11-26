// 定义宿主提供的不可变变量快照，并限制表数量与整份镜像大小。
import '../models/chat_session_failure.dart';
import 'variable_address.dart';
import 'variable_values.dart';

final class VariableSnapshot {
  factory VariableSnapshot({
    required int revision,
    required Map<VariableAddress, Map<String, Object?>> values,
  }) {
    if (values.length > maxTables) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    final frozen = <VariableAddress, VariableValues>{};
    var bytes = 0;
    for (final MapEntry(key: address, value: entries) in values.entries) {
      final table = VariableValues(entries);
      bytes += table.byteLength;
      if (bytes > maxBytes) {
        throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
      }
      frozen[address] = table;
    }
    return VariableSnapshot.fromValues(revision: revision, values: frozen);
  }

  factory VariableSnapshot.fromValues({
    required int revision,
    required Map<VariableAddress, VariableValues> values,
  }) {
    if (revision < 0 || revision > maxRevision) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
    if (values.length > maxTables) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    var bytes = 0;
    for (final value in values.values) {
      bytes += value.byteLength;
      if (bytes > maxBytes) {
        throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
      }
    }
    return VariableSnapshot._(revision, Map.unmodifiable(values));
  }

  const VariableSnapshot._(this.revision, this.values);

  static const maxRevision = 0x1fffffffffffff;
  static const maxTables = 4096;
  static const maxBytes = 4 * 1024 * 1024;

  final int revision;
  final Map<VariableAddress, VariableValues> values;

  @override
  String toString() => 'VariableSnapshot(revision: $revision, <redacted>)';
}
