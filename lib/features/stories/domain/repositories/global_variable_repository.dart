// 声明全局变量权威加载、原子写入和有界日志压缩能力。
import '../services/variable_document_owner.dart';
import '../models/variable_snapshot.dart';
import '../services/variable_write_port.dart';

abstract interface class GlobalVariableRepository implements VariableWritePort {
  Future<VariableSnapshot> load();

  /// Same CAS/deduplication contract as write, additionally fenced by lease.
  /// Validate the ID-bound revision before receipt lookup. Expired receipts
  /// return null via monotonic CAS; fresh operations never consult history.
  /// Accept vm2 for direct global stores and vo2 for an adapter's owner mapping.
  /// Null requires authoritative reload and a newly issued operation.
  Future<int?> writeLeased({
    required int expectedRevision,
    required VariableWriteOperation operation,
    required VariableWriteLease lease,
  });

  /// Compacts replay records while retaining bounded durable opId receipts.
  Future<void> compact();
}
