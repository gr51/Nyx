// 执行规则包和变量的版本迁移，任一步骤失败时返回迁移前的快照。
import '../models/rule_definition.dart';
import '../models/variable_schema.dart';

final class RuleMigrationOutcome {
  const RuleMigrationOutcome({
    required this.pack,
    required this.variables,
    required this.succeeded,
    required this.rolledBack,
    this.error,
  });

  final RulePack pack;
  final Map<String, Object?> variables;
  final bool succeeded;
  final bool rolledBack;
  final String? error;
}

/// 返回非空文本时拒绝提交迁移结果。
typedef RuleMigrationValidator = String? Function(
  RulePack pack,
  Map<String, Object?> variables,
);

final class RuleMigrator {
  const RuleMigrator();

  /// 在内存副本上执行整条迁移链；调用方仅在 succeeded 为 true 时提交。
  RuleMigrationOutcome migrate({
    required RulePack pack,
    required Map<String, Object?> variables,
    required int targetVersion,
    RuleMigrationValidator? validator,
  }) {
    var originalPack = pack;
    var originalVars = Map<String, Object?>.unmodifiable(variables);
    try {
      originalPack = pack.frozenCopy();
      originalVars = freezeRuleValues(variables);
      if (targetVersion < originalPack.version || targetVersion < 1) {
        throw const FormatException('目标版本不支持降级');
      }

      var current = originalPack;
      var values = originalVars;
      while (current.version < targetVersion) {
        final candidates = current.migrations.where(
          (step) => step.fromVersion == current.version,
        );
        if (candidates.length != 1) {
          throw FormatException('版本 ${current.version} 缺少唯一的迁移步骤');
        }
        final step = candidates.single;
        if (step.toVersion != current.version + 1 ||
            step.toVersion > targetVersion) {
          throw FormatException('无效的迁移目标版本：${step.toVersion}');
        }
        (current, values) = _applyStep(current, values, step);
      }

      current.validate();
      for (final field in current.variableSchema.fields) {
        if (!field.isDerived && !field.acceptsValue(values[field.key])) {
          throw FormatException('迁移后的变量类型不匹配：${field.key}');
        }
      }
      if (current.version != originalPack.version) {
        values = current.variableSchema.applyDefaultsAndClamp(values);
      }
      final error = validator?.call(current, values);
      if (error != null) throw FormatException(error);
      return RuleMigrationOutcome(
        pack: current,
        variables: values,
        succeeded: true,
        rolledBack: false,
      );
    } catch (error) {
      return RuleMigrationOutcome(
        pack: originalPack,
        variables: originalVars,
        succeeded: false,
        rolledBack: true,
        error: error is FormatException ? error.message : error.toString(),
      );
    }
  }

  (RulePack, Map<String, Object?>) _applyStep(
    RulePack pack,
    Map<String, Object?> values,
    RuleMigrationStep step,
  ) {
    final renames = step.renameKeys;
    final removed = step.removeKeys.toSet();
    final reserved = {
      ...values.keys,
      ...pack.variableSchema.fields.map((field) => field.key),
    }..removeAll(renames.keys);
    if ([
      ...removed,
      ...step.addDefaults.keys,
    ].any((key) => key.trim().isEmpty)) {
      throw const FormatException('迁移变量键不能为空');
    }
    for (final MapEntry(:key, :value) in renames.entries) {
      if (key.trim().isEmpty ||
          value.trim().isEmpty ||
          removed.contains(value) ||
          !reserved.add(value)) {
        throw FormatException('迁移重命名发生冲突：$key → $value');
      }
    }
    if (step.addDefaults.keys.any(removed.contains)) {
      throw const FormatException('迁移不能同时删除和添加同一个变量');
    }

    String rename(String key) => renames[key] ?? key;
    final nextValues = <String, Object?>{
      for (final MapEntry(:key, :value) in values.entries)
        if (!removed.contains(rename(key))) rename(key): value,
    };
    for (final MapEntry(:key, :value) in step.addDefaults.entries) {
      nextValues.putIfAbsent(key, () => value);
    }

    final fields = [
      for (final field in pack.variableSchema.fields)
        if (!removed.contains(rename(field.key)))
          field.copyWith(
            key: rename(field.key),
            derivedExpression: field.isDerived
                ? VariableSchemaSet.renameDerivedReferences(
                    field.derivedExpression!,
                    renames,
                  )
                : field.derivedExpression,
          ),
    ];
    final rules = [
      for (final rule in pack.rules)
        rule.copyWith(
          conditions: [
            for (final condition in rule.conditions)
              RuleCondition(
                path: _renameConditionPath(condition.path, renames),
                operator: condition.operator,
                value: condition.value,
              ),
          ],
          actions: [
            for (final action in rule.actions)
              if (action.writesVariable && action.target != null)
                action.withVariableTarget(
                  VariableSchemaSet.renameVariablePath(action.target!, renames),
                )
              else
                action,
          ],
        ),
    ];
    final next = pack
        .copyWith(
          version: step.toVersion,
          variableSchema: pack.variableSchema.copyWith(
            version: step.toVersion,
            fields: fields,
          ),
          rules: rules,
        )
        .frozenCopy();
    return (next, freezeRuleValues(nextValues));
  }

  String _renameConditionPath(String path, Map<String, String> renames) {
    const prefix = 'variables.';
    if (path == 'messageText' ||
        path == 'swipeIndex' ||
        path == 'payload' ||
        path == 'variables' ||
        path.startsWith('payload.')) {
      return path;
    }
    final explicit = path.startsWith(prefix);
    final key = explicit ? path.substring(prefix.length) : path;
    final renamed = VariableSchemaSet.renameVariablePath(key, renames);
    return explicit || renamed != key ? '$prefix$renamed' : path;
  }
}
