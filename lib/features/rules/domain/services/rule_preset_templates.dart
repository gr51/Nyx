// 提供经过校验的内置原生规则模板，覆盖 RPG、好感度与回合时间。
import '../models/rule_definition.dart';
import '../models/variable_schema.dart';

/// 可直接加入当前会话的原生规则包及用途说明。
final class RulePresetTemplate {
  const RulePresetTemplate({required this.pack, required this.description});

  final RulePack pack;
  final String description;

  String get id => pack.id;
  String get name => pack.name;
}

/// 模板标识保持稳定，重复添加时可按变量键和规则标识去重。
abstract final class RulePresetTemplates {
  static final List<RulePresetTemplate> all = _validated(const [
    RulePresetTemplate(
      description: '生命与精力范围 0–100，生命比例不高于 30% 时注入低血量提示。',
      pack: RulePack(
        id: 'preset_rpg_status',
        name: 'RPG 生命与精力状态栏',
        variableSchema: VariableSchemaSet(
          id: 'preset_rpg_status_schema',
          fields: [
            VariableFieldSchema(
              key: 'hp',
              label: '生命值',
              type: VariableValueType.number,
              defaultValue: 100,
              minValue: 0,
              maxValue: 100,
            ),
            VariableFieldSchema(
              key: 'maxHp',
              label: '生命上限',
              type: VariableValueType.number,
              defaultValue: 100,
              minValue: 1,
            ),
            VariableFieldSchema(
              key: 'mp',
              label: '精力值',
              type: VariableValueType.number,
              defaultValue: 100,
              minValue: 0,
              maxValue: 100,
            ),
            VariableFieldSchema(
              key: 'hpRatio',
              label: '生命比例',
              type: VariableValueType.number,
              defaultValue: 1,
              minValue: 0,
              maxValue: 1,
              derivedExpression: 'hp / max(1, maxHp)',
              readOnly: true,
            ),
          ],
        ),
        rules: [
          RuleDefinition(
            id: 'preset_rpg_low_hp',
            name: '低血量提示',
            trigger: RuleTriggerEvent.beforeSend,
            conditions: [
              RuleCondition(
                path: 'variables.hpRatio',
                operator: RuleConditionOperator.lte,
                value: 0.3,
              ),
            ],
            actions: [
              RuleAction.emitPromptContribution(
                id: 'preset_rpg_low_hp_prompt',
                content:
                    '当前生命值已不高于上限的 30%。描写应体现伤势、疲惫与行动限制，'
                    '优先考虑休息、治疗或规避危险，保持状态与剧情一致。',
              ),
            ],
          ),
        ],
      ),
    ),
    RulePresetTemplate(
      description: '好感度范围 −100–100：低于 30 为陌生，30 至不足 70 为友善，70 起为亲密。',
      pack: RulePack(
        id: 'preset_affection_stages',
        name: '好感度阶段系统',
        variableSchema: VariableSchemaSet(
          id: 'preset_affection_stages_schema',
          fields: [
            VariableFieldSchema(
              key: 'affection',
              label: '好感度',
              type: VariableValueType.number,
              defaultValue: 0,
              minValue: -100,
              maxValue: 100,
            ),
          ],
        ),
        rules: [
          RuleDefinition(
            id: 'preset_affection_stranger',
            name: '好感度：陌生',
            trigger: RuleTriggerEvent.beforeSend,
            conditions: [
              RuleCondition(
                path: 'variables.affection',
                operator: RuleConditionOperator.lt,
                value: 30,
              ),
            ],
            actions: [
              RuleAction.emitPromptContribution(
                id: 'preset_affection_stranger_prompt',
                content:
                    '当前关系阶段为陌生。保持角色原有性格与适当距离，'
                    '通过互动逐步建立信任，避免无依据的熟络和亲密。',
              ),
            ],
          ),
          RuleDefinition(
            id: 'preset_affection_friendly',
            name: '好感度：友善',
            trigger: RuleTriggerEvent.beforeSend,
            conditions: [
              RuleCondition(
                path: 'variables.affection',
                operator: RuleConditionOperator.gte,
                value: 30,
              ),
              RuleCondition(
                path: 'variables.affection',
                operator: RuleConditionOperator.lt,
                value: 70,
              ),
            ],
            actions: [
              RuleAction.emitPromptContribution(
                id: 'preset_affection_friendly_prompt',
                content:
                    '当前关系阶段为友善。交流可更加自然，表现适度关心和信任，'
                    '同时尊重角色性格与彼此边界。',
              ),
            ],
          ),
          RuleDefinition(
            id: 'preset_affection_intimate',
            name: '好感度：亲密',
            trigger: RuleTriggerEvent.beforeSend,
            conditions: [
              RuleCondition(
                path: 'variables.affection',
                operator: RuleConditionOperator.gte,
                value: 70,
              ),
            ],
            actions: [
              RuleAction.emitPromptContribution(
                id: 'preset_affection_intimate_prompt',
                content:
                    '当前关系阶段为亲密。可表现更深的信任、关怀与默契，'
                    '延续已建立的共同经历，保持角色性格并尊重彼此意愿。',
              ),
            ],
          ),
        ],
      ),
    ),
    RulePresetTemplate(
      description: '每次回复后回合加 1、时间推进 5 分钟，每满 5 回合提醒整理摘要。',
      pack: RulePack(
        id: 'preset_turn_time',
        name: '回合与时间推进',
        variableSchema: VariableSchemaSet(
          id: 'preset_turn_time_schema',
          fields: [
            VariableFieldSchema(
              key: 'turnCount',
              label: '回合数',
              type: VariableValueType.number,
              defaultValue: 0,
              minValue: 0,
            ),
            VariableFieldSchema(
              key: 'elapsedMinutes',
              label: '累计时间（分钟）',
              type: VariableValueType.number,
              defaultValue: 0,
              minValue: 0,
            ),
            VariableFieldSchema(
              key: 'summaryTurnRemainder',
              label: '摘要周期余数',
              type: VariableValueType.number,
              defaultValue: 0,
              derivedExpression: 'turnCount % 5',
              readOnly: true,
            ),
          ],
        ),
        rules: [
          // 引擎按优先级从小到大执行，写变量后会立即重算派生字段。
          RuleDefinition(
            id: 'preset_turn_advance',
            name: '回合与时间自增',
            priority: 10,
            trigger: RuleTriggerEvent.afterReply,
            actions: [
              RuleAction.incrementVariable(key: 'turnCount'),
              RuleAction.incrementVariable(key: 'elapsedMinutes', delta: 5),
            ],
          ),
          RuleDefinition(
            id: 'preset_turn_summary_reminder',
            name: '每 5 回合提醒摘要',
            priority: 20,
            trigger: RuleTriggerEvent.afterReply,
            conditions: [
              RuleCondition(
                path: 'variables.turnCount',
                operator: RuleConditionOperator.gt,
                value: 0,
              ),
              RuleCondition(
                path: 'variables.summaryTurnRemainder',
                operator: RuleConditionOperator.eq,
                value: 0,
              ),
            ],
            actions: [
              RuleAction.emitNotice(
                message: '又完成了 5 回合，可以整理最近的关键事件、人物关系与待办事项摘要。',
              ),
            ],
          ),
        ],
      ),
    ),
  ]);

  static List<RulePresetTemplate> _validated(
    List<RulePresetTemplate> templates,
  ) {
    for (final template in templates) {
      template.pack.validate();
    }
    return List<RulePresetTemplate>.unmodifiable(templates);
  }
}
