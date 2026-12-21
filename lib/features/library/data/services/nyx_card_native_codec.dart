// 解码有界只读 HUD 与规则诊断，严格校验原生脚本声明并保留未知原生扩展。
import '../../domain/models/nyx_card_native_blueprint.dart';
import '../../../rules/data/mappers/rule_pack_codec.dart';
import '../../../rules/domain/models/rule_definition.dart';
import 'nyxcard_document_codec.dart';
import 'nyx_card_script_codec.dart';

Map<String, Object?> encodeNyxCardNativeBlueprint(
  NyxCardNativeBlueprint blueprint,
) => {
  ...blueprint.nativeExtras,
  if (blueprint.statusHud.isNotEmpty)
    'statusHud': blueprint.statusHud.map((item) => item.toJson()).toList(growable: false),
  if (blueprint.rulePack != null)
    'rulePack': RulePackCodec.toJson(blueprint.rulePack!),
  if (blueprint.preferences != null && !blueprint.preferences!.isEmpty)
    'preferences': blueprint.preferences!.toJson(),
  if (blueprint.script != null)
    'script': NyxCardScriptCodec.encode(blueprint.script!),
};

NyxCardNativeBlueprint decodeNyxCardNativeBlueprint(
  NyxCardDocumentSuccess envelope,
) {
  final card = envelope.document['card'] as Map<String, Object?>;
  final native = card['native'];
  final diagnostics = _HudDiagnostics();
  if (native is! Map<String, Object?>) {
    if (card.containsKey('native')) {
      diagnostics.add(
        NyxCardStatusHudDiagnosticCode.invalidContainer,
        'card.native',
        '原生配置必须是对象，未读取状态 HUD',
      );
    }
    return NyxCardNativeBlueprint(
      const [],
      statusHudDiagnostics: diagnostics.items,
    );
  }
  final hud = native.containsKey('statusHud')
      ? _decodeHudItems(
          native['statusHud'],
          budget: _HudDecodeBudget(),
          seen: <String>{},
          allowGroups: true,
          diagnostics: diagnostics,
          path: 'card.native.statusHud',
        )
      : const <NyxCardStatusHudItem>[];
  final raw = native['rulePack'];
  RulePack? rulePack;
  NyxCardRulePackDiagnostic? rulePackDiagnostic;
  if (raw != null) {
    try {
      rulePack = _decodeRulePack(raw);
    } on FormatException {
      rulePackDiagnostic = const NyxCardRulePackDiagnostic();
    }
  }
  final rawPreferences = native['preferences'];
  NyxCardPreferences? preferences;
  NyxCardPreferencesDiagnostic? preferencesDiagnostic;
  if (rawPreferences != null) {
    try {
      preferences = _decodePreferences(rawPreferences);
    } on FormatException {
      preferencesDiagnostic = const NyxCardPreferencesDiagnostic();
    }
  }
  return NyxCardNativeBlueprint(
    hud,
    rulePack: rulePack,
    rulePackDiagnostic: rulePackDiagnostic,
    preferences: preferences,
    preferencesDiagnostic: preferencesDiagnostic,
    script: native.containsKey('script')
        ? NyxCardScriptCodec.decode(native['script'])
        : null,
    statusHudDiagnostics: diagnostics.items,
    nativeExtras: _unknownFields(native, const {
      'statusHud',
      'rulePack',
      'preferences',
      'script',
    }),
  );
}

Map<String, Object?> _unknownFields(
  Map<String, Object?> source,
  Set<String> known,
) => {
  for (final entry in source.entries)
    if (!known.contains(entry.key)) entry.key: entry.value,
};

RulePack _decodeRulePack(Object raw) {
  if (raw is! Map<String, Object?>) {
    throw const FormatException('原生角色卡规则格式无效');
  }
  final rawRules = raw['rules'];
  final rawSchema = raw['variableSchema'];
  final rawMigrations = raw['migrations'];
  final rawRuleList = rawRules is List ? rawRules : null;
  final rawSchemaMap = rawSchema is Map ? rawSchema : null;
  final rawFields = rawSchemaMap?['fields'];
  final rawFieldList = rawFields is List ? rawFields : null;
  final rawMigrationList = rawMigrations is List ? rawMigrations : null;
  if (rawRules is! List ||
      rawSchema is! Map<String, Object?> ||
      rawMigrations is! List ||
      rawSchemaMap == null ||
      rawRuleList == null ||
      rawMigrationList == null ||
      rawFields is! List ||
      rawRuleList.length > 128 ||
      rawFieldList == null ||
      rawFieldList.length > 128 ||
      rawMigrationList.length > 32) {
    throw const FormatException('原生角色卡规则超出支持范围');
  }
  for (final rawRule in rawRuleList) {
    if (rawRule is! Map) continue;
    final conditions = rawRule['conditions'];
    final actions = rawRule['actions'];
    if (conditions is! List ||
        actions is! List ||
        conditions.length > 32 ||
        actions.length > 32) {
      throw const FormatException('原生角色卡规则超出支持范围');
    }
  }
  final pack = RulePackCodec.fromJson(raw);
  if (pack.rules.length > 128 ||
      pack.variableSchema.fields.length > 128 ||
      pack.migrations.length > 32) {
    throw const FormatException('原生角色卡规则超出支持范围');
  }
  for (final rule in pack.rules) {
    if (rule.conditions.length > 32 ||
        rule.actions.length > 32 ||
        rule.actions.any((action) => switch (action.type) {
          RuleActionType.setVariable ||
          RuleActionType.incrementVariable ||
          RuleActionType.clampVariable ||
          RuleActionType.emitNotice => false,
          RuleActionType.emitPromptContribution ||
          RuleActionType.blockSend =>
            rule.trigger != RuleTriggerEvent.beforeSend,
          RuleActionType.rewriteOutput =>
            rule.trigger != RuleTriggerEvent.afterReply,
          RuleActionType.insertMessage =>
            rule.trigger == RuleTriggerEvent.beforeSend,
          RuleActionType.requestGeneration => false,
        })) {
      throw const FormatException('原生角色卡规则使用了尚未支持的事件或动作');
    }
  }
  pack.validate();
  return pack;
}

/// 旧 value/bar/badge 项沿用默认值；坏项独立跳过，拒绝嵌套分组。
/// 沿用 64 个被检查节点的预算（含坏项）；达到上限时记录首个未读取位置。
List<NyxCardStatusHudItem> _decodeHudItems(
  Object? raw, {
  required _HudDecodeBudget budget,
  required Set<String> seen,
  required bool allowGroups,
  required _HudDiagnostics diagnostics,
  required String path,
}) {
  if (raw is! List<Object?>) {
    diagnostics.add(
      NyxCardStatusHudDiagnosticCode.invalidContainer,
      path,
      '状态 HUD 项必须是数组',
    );
    return const [];
  }
  final items = <NyxCardStatusHudItem>[];
  for (var index = 0; index < raw.length; index++) {
    final nodePath = '$path[$index]';
    if (budget.remaining <= 0) {
      budget.reportLimit(diagnostics, nodePath);
      break;
    }
    budget.remaining--;
    final node = raw[index];
    if (node is! Map<String, Object?>) {
      diagnostics.add(
        NyxCardStatusHudDiagnosticCode.invalidNode,
        nodePath,
        '状态 HUD 节点必须是对象',
      );
      continue;
    }
    final candidateKeys = Set<String>.of(seen);
    try {
      final key = node['key'];
      final kind = node.containsKey('kind')
          ? NyxCardStatusHudItemKind.tryParse(node['kind'])
          : NyxCardStatusHudItemKind.value;
      if (kind == null) {
        diagnostics.add(
          NyxCardStatusHudDiagnosticCode.unsupportedKind,
          '$nodePath.kind',
          '不支持此状态 HUD 节点类型',
        );
        continue;
      }
      if (key is! String || !NyxCardStatusHudItem.isValidKey(key)) {
        diagnostics.add(
          NyxCardStatusHudDiagnosticCode.invalidKey,
          '$nodePath.key',
          '状态 HUD 节点键无效',
        );
        continue;
      }
      if (!candidateKeys.add(key)) {
        diagnostics.add(
          NyxCardStatusHudDiagnosticCode.duplicateKey,
          '$nodePath.key',
          '状态 HUD 节点键重复',
        );
        continue;
      }
      if (!allowGroups && kind == NyxCardStatusHudItemKind.group) {
        diagnostics.add(
          NyxCardStatusHudDiagnosticCode.nestedGroup,
          nodePath,
          '状态 HUD 分组仅支持一层',
        );
        continue;
      }
      final rawLabel = node.containsKey('label')
          ? node['label']
          : (kind == NyxCardStatusHudItemKind.divider ? '' : null);
      if (rawLabel is! String) {
        diagnostics.add(
          NyxCardStatusHudDiagnosticCode.invalidItem,
          '$nodePath.label',
          '状态 HUD 标签必须是文本',
        );
        continue;
      }
      final min = _optionalNumber(node, 'min');
      final max = _optionalNumber(node, 'max');
      final condition = _optionalText(node, 'visibleWhen');
      final template = _optionalText(node, 'template');
      final tone = node.containsKey('tone')
          ? (NyxCardStatusHudTone.tryParse(node['tone']) ??
              (throw const FormatException('NyxCard 状态色调无效')))
          : null;
      final toneRules = _decodeToneRules(node);
      final layout = switch (node['layout']) {
        null when !node.containsKey('layout') => NyxCardStatusHudLayout.column,
        'column' => NyxCardStatusHudLayout.column,
        'wrap' => NyxCardStatusHudLayout.wrap,
        'grid' => NyxCardStatusHudLayout.grid,
        _ => throw const FormatException('NyxCard 状态分组布局无效'),
      };
      final rawColumns = node['columns'];
      if (node.containsKey('columns') && rawColumns is! int) {
        throw const FormatException('NyxCard 状态网格列数无效');
      }
      final children = node['children'];
      if ((node.containsKey('children') ||
              kind == NyxCardStatusHudItemKind.group) &&
          children is! List<Object?>) {
        throw const FormatException('NyxCard 状态分组子项无效');
      }
      if (kind != NyxCardStatusHudItemKind.group && children is List<Object?> &&
          children.isNotEmpty) {
        throw const FormatException('NyxCard 状态叶项不能包含子项');
      }
      final item = NyxCardStatusHudItem(
        key: key,
        label: rawLabel,
        kind: kind,
        min: min,
        max: max,
        visibleWhen: condition,
        template: template,
        format: _decodeFormat(node),
        tone: tone,
        toneRules: toneRules,
        layout: layout,
        columns: rawColumns as int?,
        collapsible: _optionalBool(node, 'collapsible', false),
        initiallyExpanded: _optionalBool(node, 'initiallyExpanded', true),
        rawExtras: _unknownFields(node, const {
          'key', 'label', 'kind', 'min', 'max', 'visibleWhen', 'template',
          'format', 'tone', 'toneRules', 'layout', 'columns', 'collapsible',
          'initiallyExpanded', 'children',
        }),
        children: kind == NyxCardStatusHudItemKind.group
            ? _decodeHudItems(
                children,
                budget: budget,
                seen: candidateKeys,
                allowGroups: false,
                diagnostics: diagnostics,
                path: '$nodePath.children',
              )
            : const [],
      );
      items.add(item);
      seen.addAll(candidateKeys);
    } on FormatException catch (error) {
      // 构造器及字段解码器仅给出固定原因，不把卡内原始值拼入诊断。
      diagnostics.add(
        NyxCardStatusHudDiagnosticCode.invalidItem,
        nodePath,
        error.message,
      );
    }
  }
  return items;
}

NyxCardPreferences _decodePreferences(Object raw) {
  if (raw is! Map<String, Object?>) {
    throw const FormatException('NyxCard 执行偏好必须是对象');
  }
  int? optionalInt(String key) {
    if (!raw.containsKey(key)) return null;
    final value = raw[key];
    if (value is! int) throw const FormatException('NyxCard 执行偏好整数无效');
    return value;
  }

  final precedence = raw.containsKey('promptPrecedence')
      ? (NyxCardPromptPrecedence.tryParse(raw['promptPrecedence']) ??
          (throw const FormatException('NyxCard 提示词优先级无效')))
      : NyxCardPromptPrecedence.pluginsFirst;
  return NyxCardPreferences(
    temperature: _optionalNumber(raw, 'temperature'),
    topP: _optionalNumber(raw, 'topP'),
    maxTokens: optionalInt('maxTokens'),
    frequencyPenalty: _optionalNumber(raw, 'frequencyPenalty'),
    presencePenalty: _optionalNumber(raw, 'presencePenalty'),
    promptBudgetTokens: optionalInt('promptBudgetTokens'),
    promptPrecedence: precedence,
    preferredModelTag: _optionalText(raw, 'preferredModelTag'),
    rawExtras: _unknownFields(raw, const {
      'temperature',
      'topP',
      'maxTokens',
      'frequencyPenalty',
      'presencePenalty',
      'promptBudgetTokens',
      'promptPrecedence',
      'preferredModelTag',
    }),
  );
}

List<NyxCardStatusHudToneRule> _decodeToneRules(Map<String, Object?> node) {
  if (!node.containsKey('toneRules')) return const [];
  final raw = node['toneRules'];
  if (raw is! List<Object?> || raw.length > 8) {
    throw const FormatException('NyxCard 状态色调规则无效');
  }
  final rules = <NyxCardStatusHudToneRule>[];
  for (final item in raw) {
    if (item is! Map<String, Object?>) {
      throw const FormatException('NyxCard 状态色调规则无效');
    }
    final when = item['when'];
    final tone = NyxCardStatusHudTone.tryParse(item['tone']);
    if (when is! String || tone == null) {
      throw const FormatException('NyxCard 状态色调规则无效');
    }
    rules.add(NyxCardStatusHudToneRule(when: when, tone: tone));
  }
  return rules;
}

NyxCardStatusHudFormat? _decodeFormat(Map<String, Object?> node) {
  if (!node.containsKey('format')) return null;
  final raw = node['format'];
  if (raw is! Map<String, Object?>) {
    throw const FormatException('NyxCard 状态数值格式无效');
  }
  final digits = raw['decimalPlaces'];
  if (raw.containsKey('decimalPlaces') && digits is! int) {
    throw const FormatException('NyxCard 状态小数位数无效');
  }
  return NyxCardStatusHudFormat(
    decimalPlaces: digits as int?,
    prefix: _optionalText(raw, 'prefix') ?? '',
    suffix: _optionalText(raw, 'suffix') ?? '',
    rawExtras: _unknownFields(raw, const {'decimalPlaces', 'prefix', 'suffix'}),
  );
}

String? _optionalText(Map<String, Object?> node, String key) {
  if (!node.containsKey(key)) return null;
  final value = node[key];
  if (value is! String) throw const FormatException('NyxCard 状态文本无效');
  return value;
}

double? _optionalNumber(Map<String, Object?> node, String key) {
  if (!node.containsKey(key)) return null;
  final value = node[key];
  if (value is! num || !value.isFinite) {
    throw const FormatException('NyxCard 状态范围无效');
  }
  return value.toDouble();
}

bool _optionalBool(Map<String, Object?> node, String key, bool fallback) {
  if (!node.containsKey(key)) return fallback;
  final value = node[key];
  if (value is! bool) throw const FormatException('NyxCard 状态展开设置无效');
  return value;
}

final class _HudDiagnostics {
  final items = <NyxCardStatusHudDiagnostic>[];

  void add(NyxCardStatusHudDiagnosticCode code, String path, String message) {
    if (items.length >= NyxCardNativeBlueprint.maxStatusHudDiagnostics) return;
    items.add(NyxCardStatusHudDiagnostic(
      code: code,
      path: path,
      message: message,
    ));
  }
}

final class _HudDecodeBudget {
  int remaining = NyxCardNativeBlueprint.maxStatusHudItems;
  bool limitReported = false;

  void reportLimit(_HudDiagnostics diagnostics, String path) {
    if (limitReported) return;
    limitReported = true;
    diagnostics.add(
      NyxCardStatusHudDiagnosticCode.nodeLimitReached,
      path,
      '状态 HUD 达到 ${NyxCardNativeBlueprint.maxStatusHudItems} 个节点的读取上限，此位置及后续项未读取',
    );
  }
}
