// 整体提交加密模型配置并回读确认，通过版本检查避免并发草稿覆盖。
import 'package:nyx/core/platform/secure_value_store.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_configuration_failure.dart';
import 'model_configuration_mapper.dart';
import 'model_configuration_write_queue.dart';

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
    final next = ModelConfiguration(
      revision: current.revision + 1,
      providers: value.providers,
      currentTarget: value.currentTarget,
      contextTokens: value.contextTokens,
      groups: [
        for (final g in value.groups)
          g.withVersion(
            current.group(g.id) == null
                ? 1
                : current.group(g.id)!.version +
                      (current.group(g.id)!.sameRouting(g) ? 0 : 1),
          ),
      ],
    );
    final record = ModelConfigurationMapper.encode(next);
    try {
      await secureStore.write(storageKey, record);
      if (await secureStore.read(storageKey) != record) {
        throw const ModelConfigurationFailure(
          ModelConfigurationFailureKind.save,
        );
      }
      return next;
    } catch (_) {
      // Never roll back an uncertain platform write or expose raw diagnostics.
      throw const ModelConfigurationFailure(ModelConfigurationFailureKind.save);
    }
  });
}
