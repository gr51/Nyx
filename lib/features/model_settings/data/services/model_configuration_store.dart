// 整体提交加密模型配置并回读确认，通过版本检查避免并发草稿覆盖。
import 'dart:convert';

import 'package:nyx/core/platform/secure_value_store.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_configuration_failure.dart';
import 'model_configuration_mapper.dart';
import 'model_configuration_revision.dart';
import 'model_configuration_write_queue.dart';

part 'model_configuration_recovery.dart';

final class ModelConfigurationStore {
  const ModelConfigurationStore(this.secureStore);
  static const storageKey = 'nyx.model_connection.v1';
  final SecureValueStore secureStore;

  Future<ModelConfiguration> load() =>
      ModelConfigurationWriteQueue.run(secureStore, _read);

  Future<ModelConfiguration> _read() async {
    try {
      return ModelConfigurationMapper.decode(
        await secureStore.read(storageKey),
      );
    } catch (_) {
      throw const ModelConfigurationFailure(ModelConfigurationFailureKind.load);
    }
  }

  Future<ModelConfiguration> commit(
    ModelConfiguration value, {
    required int expectedRevision,
  }) => ModelConfigurationWriteQueue.run(secureStore, () async {
    if (expectedRevision < 0 || expectedRevision > 0x1fffffffffffff) {
      throw const ModelConfigurationFailure(
        ModelConfigurationFailureKind.invalid,
      );
    }
    final current = await _read();
    if (current.revision != expectedRevision) {
      // A previous write may have reached disk but failed its acknowledgement.
      // Only an identical desired document is an idempotent retry, never a merge.
      final retry = ModelConfiguration(
        revision: current.revision,
        providers: value.providers,
        currentTarget: value.currentTarget,
        contextTokens: value.contextTokens,
        purposeTargets: value.purposeTargets,
        groups: [
          for (final group in value.groups)
            group.withVersion(
              current.group(group.id)?.sameRouting(group) == true
                  ? current.group(group.id)!.version
                  : group.version,
            ),
        ],
      );
      if (expectedRevision < current.revision &&
          ModelConfigurationMapper.encode(retry) ==
              ModelConfigurationMapper.encode(current)) {
        return current;
      }
      throw const ModelConfigurationFailure(
        ModelConfigurationFailureKind.conflict,
      );
    }
    final next = ModelConfigurationRevision.next(value, current);
    await _writeConfirmed(storageKey, ModelConfigurationMapper.encode(next));
    return next;
  });

  Future<void> _writeConfirmed(String key, String record) async {
    try {
      await secureStore.write(key, record);
      if (await secureStore.read(key) == record) return;
    } catch (_) {
      // 平台错误可能包含记录内容，统一转换为脱敏失败。
    }
    throw const ModelConfigurationFailure(ModelConfigurationFailureKind.save);
  }
}
