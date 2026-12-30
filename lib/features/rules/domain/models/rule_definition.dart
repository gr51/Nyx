// 定义原生规则包、触发事件、条件判断、动作及版本迁移步骤的领域模型。
import 'rule_prompt_contribution.dart';
import 'variable_schema.dart';

/// 规则触发的事件类型。
enum RuleTriggerEvent {
  beforeSend,
  afterReply,
  messageEdited,
  messageDeleted,
  swipeChanged,
  variableChanged,
}

/// 规则条件运算符。
enum RuleConditionOperator { eq, neq, gt, gte, lt, lte, contains, exists }

/// 单条规则条件。
final class RuleCondition {
  const RuleCondition({required this.path, required this.operator, this.value});

  final String path;
  final RuleConditionOperator operator;
  final Object? value;
}

/// 规则动作类型。
enum RuleActionType {
  setVariable,
  incrementVariable,
  clampVariable,
  emitPromptContribution,
  emitNotice,
  requestGeneration,
  blockSend,
  rewriteOutput,
  insertMessage,
}

/// 规则触发的生成请求模式。
enum RuleGenerationMode { normal, raw }

/// 下游生成器应采用的输出格式；规则求值只返回意图。
enum RuleGenerationOutput { text, jsonObject, jsonSchema }

/// 规则命中后执行的单个动作。
final class RuleAction {
  const RuleAction({
    required this.type,
    this.target,
    this.value,
    this.minValue,
    this.maxValue,
    this.position,
    this.depth,
    this.order,
    this.tokenBudget,
    this.once = false,
    this.generationMode = RuleGenerationMode.normal,
    this.stream = false,
    this.generationOutput = RuleGenerationOutput.text,
    this.generationSchema,
  });

  const RuleAction.setVariable({required String key, required Object? value})
    : this(type: RuleActionType.setVariable, target: key, value: value);

  const RuleAction.incrementVariable({required String key, num delta = 1})
    : this(type: RuleActionType.incrementVariable, target: key, value: delta);

  const RuleAction.clampVariable({
    required String key,
    num? minValue,
    num? maxValue,
  }) : this(
         type: RuleActionType.clampVariable,
         target: key,
         minValue: minValue,
         maxValue: maxValue,
       );

  const RuleAction.emitPromptContribution({
    required String id,
    required String content,
    RulePromptPosition position = RulePromptPosition.afterSystem,
    int depth = 0,
    int order = 100,
    int? tokenBudget,
    bool once = false,
  }) : this(
         type: RuleActionType.emitPromptContribution,
         target: id,
         value: content,
         position: position,
         depth: depth,
         order: order,
         tokenBudget: tokenBudget,
         once: once,
       );

  const RuleAction.emitNotice({required String message})
    : this(type: RuleActionType.emitNotice, value: message);

  const RuleAction.requestGeneration({
    required String prompt,
    RuleGenerationMode mode = RuleGenerationMode.normal,
    bool stream = false,
    RuleGenerationOutput output = RuleGenerationOutput.text,
    Map<String, Object?>? jsonSchema,
  }) : this(
         type: RuleActionType.requestGeneration,
         value: prompt,
         generationMode: mode,
         stream: stream,
         generationOutput: output,
         generationSchema: jsonSchema,
       );

  const RuleAction.blockSend({required String reason})
    : this(type: RuleActionType.blockSend, value: reason);

  const RuleAction.rewriteOutput({String? find, required String replacement})
    : this(type: RuleActionType.rewriteOutput, target: find, value: replacement);

  const RuleAction.insertMessage({
    String role = 'system',
    required String content,
  }) : this(type: RuleActionType.insertMessage, target: role, value: content);

  final RuleActionType type;
  final String? target;
  final Object? value;
  final num? minValue;
  final num? maxValue;
  final RulePromptPosition? position;
  final int? depth;
  final int? order;
  final int? tokenBudget;
  final bool once;
  final RuleGenerationMode generationMode;
  final bool stream;
  final RuleGenerationOutput generationOutput;
  final Map<String, Object?>? generationSchema;

  bool get hasValidGenerationOutput => switch (generationOutput) {
    RuleGenerationOutput.text ||
    RuleGenerationOutput.jsonObject => generationSchema == null,
    RuleGenerationOutput.jsonSchema => generationSchema?.isNotEmpty == true,
  };

  bool get writesVariable => switch (type) {
    RuleActionType.setVariable ||
    RuleActionType.incrementVariable ||
    RuleActionType.clampVariable => true,
    _ => false,
  };

  RuleAction withVariableTarget(String key) => RuleAction(
    type: type,
    target: key,
    value: value,
    minValue: minValue,
    maxValue: maxValue,
  );
}

/// 单条声明式规则定义。
final class RuleDefinition {
  const RuleDefinition({
    required this.id,
    required this.name,
    this.enabled = true,
    this.priority = 100,
    this.schemaVersion = currentSchemaVersion,
    required this.trigger,
    this.conditions = const [],
    this.actions = const [],
  });

  static const currentSchemaVersion = 1;

  final String id;
  final String name;
  final bool enabled;
  final int priority;
  final int schemaVersion;
  final RuleTriggerEvent trigger;
  final List<RuleCondition> conditions;
  final List<RuleAction> actions;

  RuleDefinition copyWith({
    String? id,
    String? name,
    bool? enabled,
    int? priority,
    int? schemaVersion,
    RuleTriggerEvent? trigger,
    List<RuleCondition>? conditions,
    List<RuleAction>? actions,
  }) => RuleDefinition(
    id: id ?? this.id,
    name: name ?? this.name,
    enabled: enabled ?? this.enabled,
    priority: priority ?? this.priority,
    schemaVersion: schemaVersion ?? this.schemaVersion,
    trigger: trigger ?? this.trigger,
    conditions: conditions ?? this.conditions,
    actions: actions ?? this.actions,
  );
}

/// 规则包版本迁移步骤。
final class RuleMigrationStep {
  const RuleMigrationStep({
    required this.fromVersion,
    required this.toVersion,
    this.description = '',
    this.renameKeys = const {},
    this.addDefaults = const {},
    this.removeKeys = const [],
  });

  final int fromVersion;
  final int toVersion;
  final String description;
  final Map<String, String> renameKeys;
  final Map<String, Object?> addDefaults;
  final List<String> removeKeys;
}

/// 完整的规则包：包含变量模式、规则列表与迁移定义。
final class RulePack {
  const RulePack({
    required this.id,
    required this.name,
    this.version = 1,
    required this.variableSchema,
    this.rules = const [],
    this.migrations = const [],
  });

  final String id;
  final String name;
  final int version;
  final VariableSchemaSet variableSchema;
  final List<RuleDefinition> rules;
  final List<RuleMigrationStep> migrations;

  /// 对要持久化或迁移的数据检查声明，避免无效 DSL 被静默改写。
  void validate() {
    if (id.trim().isEmpty || name.trim().isEmpty || version < 1) {
      throw const FormatException('规则包标识、名称或版本无效');
    }
    variableSchema.validate();
    final ids = <String>{};
    for (final rule in rules) {
      if (rule.id.trim().isEmpty ||
          !ids.add(rule.id) ||
          rule.name.trim().isEmpty ||
          rule.schemaVersion != RuleDefinition.currentSchemaVersion) {
        throw FormatException('规则标识重复、名称为空或版本不受支持：${rule.id}');
      }
      for (final condition in rule.conditions) {
        if (condition.path.trim().isEmpty) {
          throw FormatException('规则条件缺少字段：${rule.name}');
        }
        freezeRuleValue(condition.value);
      }
      for (final action in rule.actions) {
        freezeRuleValue(action.value);
        final valid = switch (action.type) {
          RuleActionType.setVariable =>
            action.target?.trim().isNotEmpty == true,
          RuleActionType.incrementVariable =>
            action.target?.trim().isNotEmpty == true &&
                (action.value == null || parseRuleNumber(action.value) != null),
          RuleActionType.clampVariable =>
            action.target?.trim().isNotEmpty == true &&
                (action.minValue?.isFinite ?? true) &&
                (action.maxValue?.isFinite ?? true) &&
                (action.minValue == null ||
                    action.maxValue == null ||
                    action.minValue! <= action.maxValue!),
          RuleActionType.emitPromptContribution =>
            _hasText(action.value) &&
                (action.target == null || action.target!.trim().isNotEmpty) &&
                (action.depth ?? 0) >= 0 &&
                (action.tokenBudget ?? 0) >= 0,
          RuleActionType.emitNotice => _hasText(action.value),
          RuleActionType.requestGeneration =>
            _hasText(action.value) && action.hasValidGenerationOutput,
          RuleActionType.blockSend =>
            action.value == null || action.value is String,
          RuleActionType.rewriteOutput =>
            action.value is String &&
                (action.value as String).length <= 65536 &&
                (action.target == null || action.target!.isNotEmpty),
          RuleActionType.insertMessage =>
            _hasText(action.value) &&
                (action.value as String).length <= 16384 &&
                const {'system', 'assistant', 'user'}
                    .contains(action.target ?? 'system'),
        };
        if (!valid) throw FormatException('规则动作参数无效：${rule.name}');
        freezeRuleValue(action.generationSchema);
      }
    }
  }

  static bool _hasText(Object? value) =>
      value is String && value.trim().isNotEmpty;

  RulePack frozenCopy() => copyWith(
    variableSchema: variableSchema.copyWith(
      fields: List.unmodifiable(
        variableSchema.fields.map(
          (field) =>
              field.copyWith(defaultValue: freezeRuleValue(field.defaultValue)),
        ),
      ),
    ),
    rules: List.unmodifiable(
      rules.map(
        (rule) => rule.copyWith(
          conditions: List.unmodifiable(
            rule.conditions.map(
              (condition) => RuleCondition(
                path: condition.path,
                operator: condition.operator,
                value: freezeRuleValue(condition.value),
              ),
            ),
          ),
          actions: List.unmodifiable(
            rule.actions.map(
              (action) => RuleAction(
                type: action.type,
                target: action.target,
                value: freezeRuleValue(action.value),
                minValue: action.minValue,
                maxValue: action.maxValue,
                position: action.position,
                depth: action.depth,
                order: action.order,
                tokenBudget: action.tokenBudget,
                once: action.once,
                generationMode: action.generationMode,
                stream: action.stream,
                generationOutput: action.generationOutput,
                generationSchema: action.generationSchema == null
                    ? null
                    : freezeRuleValues(action.generationSchema!),
              ),
            ),
          ),
        ),
      ),
    ),
    migrations: List.unmodifiable(
      migrations.map(
        (step) => RuleMigrationStep(
          fromVersion: step.fromVersion,
          toVersion: step.toVersion,
          description: step.description,
          renameKeys: Map.unmodifiable(step.renameKeys),
          addDefaults: freezeRuleValues(step.addDefaults),
          removeKeys: List.unmodifiable(step.removeKeys),
        ),
      ),
    ),
  );

  RulePack copyWith({
    String? id,
    String? name,
    int? version,
    VariableSchemaSet? variableSchema,
    List<RuleDefinition>? rules,
    List<RuleMigrationStep>? migrations,
  }) => RulePack(
    id: id ?? this.id,
    name: name ?? this.name,
    version: version ?? this.version,
    variableSchema: variableSchema ?? this.variableSchema,
    rules: rules ?? this.rules,
    migrations: migrations ?? this.migrations,
  );
}
