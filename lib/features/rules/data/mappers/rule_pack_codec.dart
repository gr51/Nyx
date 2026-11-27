// 在 SQLite 文档与规则领域模型之间映射，并拒绝无法识别的持久化格式。
import '../../domain/models/rule_definition.dart';
import '../../domain/models/rule_prompt_contribution.dart';
import '../../domain/models/variable_schema.dart';

final class RulePackCodec {
  static Map<String, Object?> toJson(RulePack pack) => {
    'formatVersion': 1,
    'id': pack.id,
    'name': pack.name,
    'version': pack.version,
    'variableSchema': {
      'id': pack.variableSchema.id,
      'version': pack.variableSchema.version,
      'fields': [
        for (final field in pack.variableSchema.fields)
          {
            'key': field.key,
            'label': field.label,
            'type': field.type.name,
            'defaultValue': field.defaultValue,
            'minValue': field.minValue,
            'maxValue': field.maxValue,
            'derivedExpression': field.derivedExpression,
            'readOnly': field.readOnly,
          },
      ],
    },
    'rules': [
      for (final rule in pack.rules)
        {
          'id': rule.id,
          'name': rule.name,
          'enabled': rule.enabled,
          'priority': rule.priority,
          'schemaVersion': rule.schemaVersion,
          'trigger': rule.trigger.name,
          'conditions': [
            for (final c in rule.conditions)
              {'path': c.path, 'operator': c.operator.name, 'value': c.value},
          ],
          'actions': [
            for (final a in rule.actions)
              {
                'type': a.type.name,
                'target': a.target,
                'value': a.value,
                'minValue': a.minValue,
                'maxValue': a.maxValue,
                'position': a.position?.name,
                'depth': a.depth,
                'order': a.order,
                'tokenBudget': a.tokenBudget,
                'once': a.once,
                'generationMode': a.generationMode.name,
                'stream': a.stream,
                'generationOutput': a.generationOutput.name,
                'generationSchema': a.generationSchema,
              },
          ],
        },
    ],
    'migrations': [
      for (final m in pack.migrations)
        {
          'fromVersion': m.fromVersion,
          'toVersion': m.toVersion,
          'description': m.description,
          'renameKeys': m.renameKeys,
          'addDefaults': m.addDefaults,
          'removeKeys': m.removeKeys,
        },
    ],
  };

  static RulePack fromJson(Map<String, Object?> json) {
    if (json.containsKey('formatVersion') && json['formatVersion'] != 1) {
      throw const FormatException('规则文档格式版本不受支持');
    }
    final schema = _object(json['variableSchema']);
    return RulePack(
      id: _required<String>(json, 'id'),
      name: _required<String>(json, 'name'),
      version: _required<int>(json, 'version'),
      variableSchema: VariableSchemaSet(
        id: _required<String>(schema, 'id'),
        version: _required<int>(schema, 'version'),
        fields: _list(schema, 'fields').map(_fieldFromJson).toList(),
      ),
      rules: _list(json, 'rules').map(_ruleFromJson).toList(),
      migrations: _list(json, 'migrations').map(_migrationFromJson).toList(),
    );
  }

  static VariableFieldSchema _fieldFromJson(Map<String, Object?> json) =>
      VariableFieldSchema(
        key: _required<String>(json, 'key'),
        label: _required<String>(json, 'label'),
        type: _enum(json['type'], VariableValueType.values),
        defaultValue: json['defaultValue'],
        minValue: _optional<num>(json, 'minValue'),
        maxValue: _optional<num>(json, 'maxValue'),
        derivedExpression: _optional<String>(json, 'derivedExpression'),
        readOnly: _required<bool>(json, 'readOnly'),
      );

  static RuleDefinition _ruleFromJson(Map<String, Object?> json) =>
      RuleDefinition(
        id: _required<String>(json, 'id'),
        name: _required<String>(json, 'name'),
        enabled: _required<bool>(json, 'enabled'),
        priority: _required<int>(json, 'priority'),
        schemaVersion: _required<int>(json, 'schemaVersion'),
        trigger: _enum(json['trigger'], RuleTriggerEvent.values),
        conditions: _list(json, 'conditions').map(_conditionFromJson).toList(),
        actions: _list(json, 'actions').map(_actionFromJson).toList(),
      );

  static RuleCondition _conditionFromJson(Map<String, Object?> json) =>
      RuleCondition(
        path: _required<String>(json, 'path'),
        operator: _enum(json['operator'], RuleConditionOperator.values),
        value: json['value'],
      );

  static RuleAction _actionFromJson(Map<String, Object?> json) => RuleAction(
    type: _enum(json['type'], RuleActionType.values),
    target: _optional<String>(json, 'target'),
    value: json['value'],
    minValue: _optional<num>(json, 'minValue'),
    maxValue: _optional<num>(json, 'maxValue'),
    position: json['position'] == null
        ? null
        : _enum(json['position'], RulePromptPosition.values),
    depth: _optional<int>(json, 'depth'),
    order: _optional<int>(json, 'order'),
    tokenBudget: _optional<int>(json, 'tokenBudget'),
    once: _required<bool>(json, 'once'),
    generationMode: _enum(json['generationMode'], RuleGenerationMode.values),
    stream: json.containsKey('stream')
        ? _required<bool>(json, 'stream')
        : false,
    generationOutput: json.containsKey('generationOutput')
        ? _enum(json['generationOutput'], RuleGenerationOutput.values)
        : RuleGenerationOutput.text,
    generationSchema: json['generationSchema'] == null
        ? null
        : _object(json['generationSchema']),
  );

  static RuleMigrationStep _migrationFromJson(Map<String, Object?> json) =>
      RuleMigrationStep(
        fromVersion: _required<int>(json, 'fromVersion'),
        toVersion: _required<int>(json, 'toVersion'),
        description: _required<String>(json, 'description'),
        renameKeys: _object(
          json['renameKeys'],
        ).map((key, value) => MapEntry(key, _as<String>(value, 'renameKeys'))),
        addDefaults: _object(json['addDefaults']),
        removeKeys: [
          for (final item in _required<List>(json, 'removeKeys'))
            _as<String>(item, 'removeKeys'),
        ],
      );

  static T _as<T extends Object>(Object? value, String field) {
    if (value is T) return value;
    throw FormatException('规则文档字段类型无效：$field');
  }

  static T _required<T extends Object>(Map<String, Object?> json, String key) =>
      _as<T>(json[key], key);

  static T? _optional<T extends Object>(
    Map<String, Object?> json,
    String key,
  ) => json[key] == null ? null : _required<T>(json, key);

  static Map<String, Object?> _object(Object? value) {
    if (value is! Map) throw const FormatException('规则文档对象无效');
    return value.map((key, item) => MapEntry(_as<String>(key, '对象键'), item));
  }

  static Iterable<Map<String, Object?>> _list(
    Map<String, Object?> json,
    String key,
  ) => _required<List>(json, key).map(_object);

  static T _enum<T extends Enum>(Object? value, List<T> values) =>
      values.firstWhere(
        (item) => item.name == value,
        orElse: () => throw FormatException('不支持的规则文档枚举值：$value'),
      );
}
