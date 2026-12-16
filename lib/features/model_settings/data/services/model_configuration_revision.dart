// 统一模型配置提交与恢复的修订推进规则，确保发布和回滚身份可精确重建。
import '../../domain/models/model_configuration.dart';

abstract final class ModelConfigurationRevision {
  static ModelConfiguration next(
    ModelConfiguration value,
    ModelConfiguration current,
  ) => ModelConfiguration(
    revision: current.revision + 1,
    providers: value.providers,
    currentTarget: value.currentTarget,
    contextTokens: value.contextTokens,
    purposeTargets: value.purposeTargets,
    groups: [
      for (final group in value.groups)
        group.withVersion(
          current.group(group.id) == null
              ? 1
              : current.group(group.id)!.version +
                    (current.group(group.id)!.sameRouting(group) ? 0 : 1),
        ),
    ],
  );
}
