// 在平台安全存储中暂存完整模型配置，串行发布并按实际落盘状态恢复。
part of 'model_configuration_store.dart';

const _recoverySlotKey = 'nyx.model_connection.restore.v1';
final _recoveryIdPattern = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
const _recoverySlotLimit = 4 * ModelConfigurationMapper.maxBytes + 512;

extension ModelConfigurationRecovery on ModelConfigurationStore {
  Future<void> publishRecovery(
    String transactionId,
    ModelConfiguration Function(ModelConfiguration previous) prepare,
  ) => _runRecovery(transactionId, () async {
    final existing = await _readRecoverySlot();
    final _ModelRecoverySlot slot;
    if (existing == null ||
        (existing.finalized && existing.id != transactionId)) {
      final previous = await _read();
      final published = ModelConfigurationRevision.next(
        prepare(previous),
        previous,
      );
      slot = _ModelRecoverySlot.prepare(transactionId, previous, published);
      // 发布前回读确认完整槽，含凭据的快照仅由安全存储持久化。
      await _writeConfirmed(_recoverySlotKey, slot.encode());
    } else {
      if (existing.id != transactionId ||
          existing.finalized ||
          existing.rollingBack) {
        _recoveryConflict();
      }
      slot = existing;
      final previous = ModelConfigurationMapper.decode(slot.previous);
      final desired = ModelConfigurationRevision.next(prepare(previous), previous);
      if (ModelConfigurationMapper.encode(desired) != slot.published) {
        _recoveryConflict();
      }
    }
    final current = await _readRecoveryCurrent();
    if (current == slot.published) return;
    if (current != slot.previous) _recoveryConflict();
    await _writeConfirmed(ModelConfigurationStore.storageKey, slot.published!);
  });

  Future<void> rollbackRecovery(String transactionId) =>
      _runRecovery(transactionId, () async {
        final slot = await _readRecoverySlot();
        if (slot == null || slot.finalized) return;
        if (slot.id != transactionId) _recoveryConflict();
        final current = await _readRecoveryCurrent();
        if (current != slot.previous &&
            current != slot.published &&
            (!slot.rollingBack || current != slot.restored)) {
          _recoveryConflict();
        }
        if (!slot.rollingBack) {
          await _writeConfirmed(_recoverySlotKey, slot.rollbackIntent().encode());
        }
        // 旧版本未被替换，或回滚已落盘但回执丢失时，均不再推进修订号。
        if (current != slot.published) return;
        await _writeConfirmed(ModelConfigurationStore.storageKey, slot.restored!);
      });

  Future<void> clearRecovery(String transactionId) =>
      _runRecovery(transactionId, () async {
        final slot = await _readRecoverySlot();
        if (slot == null || slot.finalized) return;
        if (slot.id != transactionId) _recoveryConflict();
        final current = await _readRecoveryCurrent();
        final terminal = slot.rollingBack
            ? current == slot.previous || current == slot.restored
            : current == slot.published;
        if (!terminal) _recoveryConflict();
        // 安全存储端口以无凭据终态记录覆盖快照，重复清理无需改写配置。
        await _writeConfirmed(
          _recoverySlotKey,
          _ModelRecoverySlot.finalize(transactionId).encode(),
        );
      });

  Future<T> _runRecovery<T>(String transactionId, Future<T> Function() action) =>
      ModelConfigurationWriteQueue.run(secureStore, () async {
        if (!_recoveryIdPattern.hasMatch(transactionId)) {
          throw const ModelConfigurationFailure(ModelConfigurationFailureKind.invalid);
        }
        try {
          return await action();
        } on ModelConfigurationFailure {
          rethrow;
        } catch (_) {
          throw const ModelConfigurationFailure(ModelConfigurationFailureKind.invalid);
        }
      });

  Future<String> _readRecoveryCurrent() async =>
      ModelConfigurationMapper.encode(await _read());

  Future<_ModelRecoverySlot?> _readRecoverySlot() async {
    try {
      final record = await secureStore.read(_recoverySlotKey);
      return record == null ? null : _ModelRecoverySlot.decode(record);
    } catch (_) {
      throw const ModelConfigurationFailure(ModelConfigurationFailureKind.load);
    }
  }
}

Never _recoveryConflict() => throw const ModelConfigurationFailure(
  ModelConfigurationFailureKind.conflict,
);

final class _ModelRecoverySlot {
  const _ModelRecoverySlot._(
    this.id,
    this.previous,
    this.published,
    this.restored, {
    this.rollingBack = false,
  });

  const _ModelRecoverySlot.finalize(String id) : this._(id, null, null, null);

  factory _ModelRecoverySlot.prepare(
    String id,
    ModelConfiguration previous,
    ModelConfiguration published,
  ) => _ModelRecoverySlot._(
    id,
    ModelConfigurationMapper.encode(previous),
    ModelConfigurationMapper.encode(published),
    ModelConfigurationMapper.encode(
      ModelConfigurationRevision.next(previous, published),
    ),
  );

  final String id;
  final String? previous;
  final String? published;
  final String? restored;
  final bool rollingBack;

  bool get finalized => previous == null;

  _ModelRecoverySlot rollbackIntent() => _ModelRecoverySlot._(
    id, previous, published, restored, rollingBack: true,
  );

  String encode() => jsonEncode({
    'id': id,
    if (!finalized) ...{
      'previous': previous,
      'published': published,
      'rollingBack': rollingBack,
    },
  });

  static _ModelRecoverySlot decode(String record) {
    if (record.length > _recoverySlotLimit) throw const FormatException();
    final value = jsonDecode(record);
    if (value is! Map<String, dynamic>) throw const FormatException();
    final id = value['id'];
    if (id is! String || !_recoveryIdPattern.hasMatch(id)) {
      throw const FormatException();
    }
    if (value.length == 1 && record == _ModelRecoverySlot.finalize(id).encode()) {
      return _ModelRecoverySlot.finalize(id);
    }
    final previous = value['previous'];
    final published = value['published'];
    final rollingBack = value['rollingBack'];
    if (previous is! String || published is! String || rollingBack is! bool) {
      throw const FormatException();
    }
    final oldValue = ModelConfigurationMapper.decode(previous);
    final newValue = ModelConfigurationMapper.decode(published);
    if (ModelConfigurationMapper.encode(
          ModelConfigurationRevision.next(newValue, oldValue),
        ) != published) {
      throw const FormatException();
    }
    final prepared = _ModelRecoverySlot.prepare(id, oldValue, newValue);
    final slot = rollingBack ? prepared.rollbackIntent() : prepared;
    if (slot.encode() != record) throw const FormatException();
    return slot;
  }
}
