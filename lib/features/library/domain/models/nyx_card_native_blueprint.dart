// 定义 NyxCard 原生 HUD、规则、执行偏好及脚本蓝图，提供有界只读状态投影。
import 'dart:convert';

import '../../../../domain/models/sampling_parameters.dart';
import '../../../../domain/services/template_evaluator.dart';
import '../../../rules/domain/models/rule_definition.dart';
import 'nyx_card_script_blueprint.dart';

export 'nyx_card_script_blueprint.dart' show NyxCardScriptBlueprint;

/// HUD 语义色调，映射到宿主 Material ColorScheme，避免任意样式注入。
enum NyxCardStatusHudTone {
  neutral('neutral'),
  positive('positive'),
  warning('warning'),
  danger('danger'),
  accent('accent');

  const NyxCardStatusHudTone(this.id);
  final String id;

  static NyxCardStatusHudTone? tryParse(Object? raw) => switch (raw) {
    'neutral' => neutral,
    'positive' => positive,
    'warning' => warning,
    'danger' => danger,
    'accent' => accent,
    _ => null,
  };
}

/// 按声明顺序求值的条件色调；首个命中条件的规则决定显示色调。
final class NyxCardStatusHudToneRule {
  NyxCardStatusHudToneRule({
    required this.when,
    required this.tone,
  }) {
    if (when.trim().isEmpty ||
        when.length > 256 ||
        when.contains(_controls) ||
        when.contains('<%') ||
        when.contains('%>') ||
        !_validCondition(when)) {
      throw const FormatException('NyxCard 状态色调条件无效');
    }
  }

  final String when;
  final NyxCardStatusHudTone tone;

  Map<String, Object?> toJson() => {'when': when, 'tone': tone.id};
}

/// 提示词注入与规则层相对已安装插件的优先顺序。
enum NyxCardPromptPrecedence {
  pluginsFirst('pluginsFirst'),
  cardFirst('cardFirst');

  const NyxCardPromptPrecedence(this.id);
  final String id;

  static NyxCardPromptPrecedence? tryParse(Object? raw) => switch (raw) {
    'pluginsFirst' => pluginsFirst,
    'cardFirst' => cardFirst,
    _ => null,
  };
}

/// 卡级执行偏好：作为低优先级默认值，绝不覆盖用户在当前会话中显式设置的采样或规则。
final class NyxCardPreferences {
  NyxCardPreferences({
    this.temperature,
    this.topP,
    this.maxTokens,
    this.frequencyPenalty,
    this.presencePenalty,
    this.promptBudgetTokens,
    this.promptPrecedence = NyxCardPromptPrecedence.pluginsFirst,
    this.preferredModelTag,
    Map<String, Object?> rawExtras = const {},
  }) : rawExtras = Map.unmodifiable(rawExtras) {
    if ((temperature != null &&
            (!temperature!.isFinite || temperature! < 0 || temperature! > 2)) ||
        (topP != null && (!topP!.isFinite || topP! < 0 || topP! > 1)) ||
        (maxTokens != null && (maxTokens! < 1 || maxTokens! > 131072)) ||
        (frequencyPenalty != null &&
            (!frequencyPenalty!.isFinite ||
                frequencyPenalty! < -2 ||
                frequencyPenalty! > 2)) ||
        (presencePenalty != null &&
            (!presencePenalty!.isFinite ||
                presencePenalty! < -2 ||
                presencePenalty! > 2)) ||
        (promptBudgetTokens != null &&
            (promptBudgetTokens! < 128 || promptBudgetTokens! > 65536)) ||
        (preferredModelTag != null &&
            (preferredModelTag!.trim().isEmpty ||
                preferredModelTag!.length > 64 ||
                preferredModelTag!.contains(_controls)))) {
      throw const FormatException('NyxCard 执行偏好无效');
    }
  }

  final double? temperature;
  final double? topP;
  final int? maxTokens;
  final double? frequencyPenalty;
  final double? presencePenalty;
  final int? promptBudgetTokens;
  final NyxCardPromptPrecedence promptPrecedence;
  final String? preferredModelTag;
  final Map<String, Object?> rawExtras;

  bool get isEmpty =>
      temperature == null &&
      topP == null &&
      maxTokens == null &&
      frequencyPenalty == null &&
      presencePenalty == null &&
      promptBudgetTokens == null &&
      promptPrecedence == NyxCardPromptPrecedence.pluginsFirst &&
      preferredModelTag == null &&
      rawExtras.isEmpty;

  /// 将卡级采样偏好叠在预设/全局基线之上，由调用方再叠会话显式采样覆盖。
  SamplingParameters applySamplingDefaults(SamplingParameters base) =>
      SamplingParameters(
        temperature: temperature ?? base.temperature,
        topP: topP ?? base.topP,
        frequencyPenalty: frequencyPenalty ?? base.frequencyPenalty,
        presencePenalty: presencePenalty ?? base.presencePenalty,
        maxTokens: maxTokens ?? base.maxTokens,
        omitMaxTokens: maxTokens == null && base.omitMaxTokens,
        topK: base.topK,
        minP: base.minP,
        repetitionPenalty: base.repetitionPenalty,
        stop: base.stop,
        seed: base.seed,
      );

  Map<String, Object?> toJson() => {
    ...rawExtras,
    if (temperature != null) 'temperature': temperature,
    if (topP != null) 'topP': topP,
    if (maxTokens != null) 'maxTokens': maxTokens,
    if (frequencyPenalty != null) 'frequencyPenalty': frequencyPenalty,
    if (presencePenalty != null) 'presencePenalty': presencePenalty,
    if (promptBudgetTokens != null) 'promptBudgetTokens': promptBudgetTokens,
    if (promptPrecedence != NyxCardPromptPrecedence.pluginsFirst)
      'promptPrecedence': promptPrecedence.id,
    if (preferredModelTag != null) 'preferredModelTag': preferredModelTag,
  };
}

/// 数值格式仅控制显示；不改变变量原值或进度计算。
final class NyxCardStatusHudFormat {
  NyxCardStatusHudFormat({
    this.decimalPlaces,
    this.prefix = '',
    this.suffix = '',
    Map<String, Object?> rawExtras = const {},
  }) : rawExtras = Map.unmodifiable(rawExtras) {
    if ((decimalPlaces != null && (decimalPlaces! < 0 || decimalPlaces! > 6)) ||
        prefix.length > 24 || suffix.length > 24 ||
        prefix.contains(_controls) || suffix.contains(_controls)) {
      throw const FormatException('NyxCard 状态数值格式无效');
    }
  }

  final int? decimalPlaces;
  final String prefix;
  final String suffix;
  final Map<String, Object?> rawExtras;

  Map<String, Object?> toJson() => {
    ...rawExtras,
    if (decimalPlaces != null) 'decimalPlaces': decimalPlaces,
    if (prefix.isNotEmpty) 'prefix': prefix,
    if (suffix.isNotEmpty) 'suffix': suffix,
  };

  String display(Object? value) {
    if (value == null) return '—';
    final digits = decimalPlaces;
    final text = value is num && digits != null
        ? value.toStringAsFixed(digits)
        : _displayScalar(value);
    return '$prefix$text$suffix';
  }

}

/// 叶项读取当前会话标量；group 只容纳一层叶项，不持有写入或执行能力。
final class NyxCardStatusHudItem {
  NyxCardStatusHudItem({
    required this.key,
    required this.label,
    this.kind = NyxCardStatusHudItemKind.value,
    this.min,
    this.max,
    this.visibleWhen,
    this.template,
    this.format,
    this.tone,
    Iterable<NyxCardStatusHudToneRule> toneRules = const [],
    Iterable<NyxCardStatusHudItem> children = const [],
    this.layout = NyxCardStatusHudLayout.column,
    this.columns,
    this.collapsible = false,
    this.initiallyExpanded = true,
    Map<String, Object?> rawExtras = const {},
  }) : toneRules = List.unmodifiable(toneRules),
       children = List.unmodifiable(children),
       rawExtras = Map.unmodifiable(rawExtras) {
    final lower = min;
    final upper = max;
    final labelInvalid = kind == NyxCardStatusHudItemKind.divider
        ? label.length > 80 || label.contains(_controls)
        : label.trim().isEmpty || label.length > 80 || label.contains(_controls);
    if (!isValidKey(key) ||
        labelInvalid ||
        (kind == NyxCardStatusHudItemKind.bar
            ? lower == null || upper == null || !lower.isFinite ||
                !upper.isFinite || lower >= upper || !(upper - lower).isFinite
            : lower != null || upper != null)) {
      throw const FormatException('NyxCard 状态 HUD 项无效');
    }
    final condition = visibleWhen;
    if (condition != null &&
        (condition.trim().isEmpty || condition.length > 256 ||
            condition.contains(_controls) || condition.contains('<%') ||
            condition.contains('%>') ||
            !_validCondition(condition))) {
      throw const FormatException('NyxCard 状态可见条件无效');
    }
    final text = template;
    if (kind == NyxCardStatusHudItemKind.text) {
      if (text == null || text.trim().isEmpty || text.length > 512 ||
          text.contains(_textControls) || !_validTemplate(text)) {
        throw const FormatException('NyxCard 状态文本模板无效');
      }
    } else if (text != null) {
      throw const FormatException('NyxCard 非文本状态项不能声明模板');
    }
    if (this.toneRules.length > 8) {
      throw const FormatException('NyxCard 状态色调规则过多');
    }
    if ((kind == NyxCardStatusHudItemKind.group ||
            kind == NyxCardStatusHudItemKind.divider) &&
        (tone != null || this.toneRules.isNotEmpty)) {
      throw const FormatException('NyxCard 分组或分隔项不能声明色调');
    }
    if (kind == NyxCardStatusHudItemKind.group) {
      if (this.children.isEmpty ||
          this.children.length > NyxCardNativeBlueprint.maxStatusHudItems ||
          this.children.any((child) => child.kind == NyxCardStatusHudItemKind.group) ||
          format != null ||
          (columns != null &&
              (layout != NyxCardStatusHudLayout.grid ||
                  columns! < 2 ||
                  columns! > 4))) {
        throw const FormatException('NyxCard 状态分组无效');
      }
    } else if (this.children.isNotEmpty || collapsible || !initiallyExpanded ||
        layout != NyxCardStatusHudLayout.column || columns != null) {
      throw const FormatException('NyxCard 状态叶项不能声明分组布局');
    }
    if ((kind == NyxCardStatusHudItemKind.text ||
            kind == NyxCardStatusHudItemKind.divider) &&
        format != null) {
      throw const FormatException('NyxCard 文本或分隔状态项不能声明数值格式');
    }
  }

  static final _keyPattern = RegExp(r'^[A-Za-z][A-Za-z0-9_.-]{0,63}$');
  static bool isValidKey(String key) =>
      _keyPattern.stringMatch(key) == key &&
      !const {'constructor', 'prototype'}.contains(key);

  final String key;
  final String label;
  final NyxCardStatusHudItemKind kind;
  final double? min;
  final double? max;

  /// 复用纯 Dart 模板引擎的标量比较、逻辑与 getvar；不支持其他调用或赋值。
  final String? visibleWhen;

  /// 复用既有 <% if (...) { %> / <%- getvar('key') %> 安全模板子集。
  final String? template;
  final NyxCardStatusHudFormat? format;
  final NyxCardStatusHudTone? tone;
  final List<NyxCardStatusHudToneRule> toneRules;
  final List<NyxCardStatusHudItem> children;
  final NyxCardStatusHudLayout layout;
  final int? columns;
  final bool collapsible;
  final bool initiallyExpanded;
  final Map<String, Object?> rawExtras;

  Map<String, Object?> toJson() => {
    ...rawExtras,
    'key': key,
    'label': label,
    'kind': kind.id,
    if (min != null) 'min': min,
    if (max != null) 'max': max,
    if (visibleWhen != null) 'visibleWhen': visibleWhen,
    if (template != null) 'template': template,
    if (format != null) 'format': format!.toJson(),
    if (tone != null) 'tone': tone!.id,
    if (toneRules.isNotEmpty)
      'toneRules': toneRules.map((rule) => rule.toJson()).toList(growable: false),
    if (kind == NyxCardStatusHudItemKind.group) ...{
      'children': children.map((child) => child.toJson()).toList(growable: false),
      'layout': layout.name,
      if (columns != null) 'columns': columns,
      'collapsible': collapsible,
      'initiallyExpanded': initiallyExpanded,
    },
  };
}

enum NyxCardStatusHudItemKind {
  value('value'),
  bar('bar'),
  badge('badge'),
  text('text'),
  divider('divider'),
  group('group');

  const NyxCardStatusHudItemKind(this.id);
  final String id;

  static NyxCardStatusHudItemKind? tryParse(Object? raw) => switch (raw) {
    'value' => value,
    'bar' => bar,
    'badge' => badge,
    'text' => text,
    'divider' => divider,
    'group' => group,
    _ => null,
  };
}

enum NyxCardStatusHudLayout { column, wrap, grid }

enum NyxCardDiagnosticSeverity { error, warning, info }

/// 原生卡诊断只描述位置和原因，不携带原始节点或会话变量。
abstract interface class NyxCardNativeDiagnostic {
  NyxCardDiagnosticSeverity get severity;
  String get path;
  String get message;
}

final class NyxCardRulePackDiagnostic implements NyxCardNativeDiagnostic {
  const NyxCardRulePackDiagnostic();

  @override
  NyxCardDiagnosticSeverity get severity => NyxCardDiagnosticSeverity.error;

  @override
  String get path => 'card.native.rulePack';

  @override
  String get message => '规则包格式无效或超出 NyxCard 支持范围，未启用卡片规则';
}

final class NyxCardPreferencesDiagnostic implements NyxCardNativeDiagnostic {
  const NyxCardPreferencesDiagnostic();

  @override
  NyxCardDiagnosticSeverity get severity => NyxCardDiagnosticSeverity.warning;

  @override
  String get path => 'card.native.preferences';

  @override
  String get message => '执行偏好格式无效，已忽略卡片偏好并回退默认配置';
}

final class NyxCardStatusHudDiagnostic implements NyxCardNativeDiagnostic {
  NyxCardStatusHudDiagnostic({
    required this.code,
    required String path,
    required String message,
    NyxCardDiagnosticSeverity? severity,
  }) : severity =
           severity ??
           (code == NyxCardStatusHudDiagnosticCode.nodeLimitReached
               ? NyxCardDiagnosticSeverity.warning
               : NyxCardDiagnosticSeverity.error),
       path = String.fromCharCodes(path.runes.take(160)),
       message = String.fromCharCodes(message.runes.take(160));

  final NyxCardStatusHudDiagnosticCode code;

  @override
  final NyxCardDiagnosticSeverity severity;

  /// 文档位置，例如 card.native.statusHud[0].children[1]。
  @override
  final String path;
  @override
  final String message;
}

enum NyxCardStatusHudDiagnosticCode {
  invalidContainer,
  invalidNode,
  invalidKey,
  duplicateKey,
  unsupportedKind,
  nestedGroup,
  invalidItem,
  nodeLimitReached,
}

/// 原生卡的只读视图、规则包、执行偏好和脚本描述分别携带；读取蓝图不执行脚本。
final class NyxCardNativeBlueprint {
  NyxCardNativeBlueprint(
    Iterable<NyxCardStatusHudItem> statusHud, {
    RulePack? rulePack,
    this.script,
    this.preferences,
    this.rulePackDiagnostic,
    this.preferencesDiagnostic,
    Map<String, Object?> nativeExtras = const {},
    Iterable<NyxCardStatusHudDiagnostic> statusHudDiagnostics = const [],
  }) : statusHud = List.unmodifiable(statusHud),
       statusHudDiagnostics = List.unmodifiable(
         statusHudDiagnostics.take(maxStatusHudDiagnostics),
       ),
       rulePack = rulePack?.frozenCopy(),
       nativeExtras = Map.unmodifiable(nativeExtras) {
    if (rulePack != null && rulePackDiagnostic != null) {
      throw ArgumentError('规则包有效时不能同时声明规则诊断');
    }
    if (preferences != null && preferencesDiagnostic != null) {
      throw ArgumentError('执行偏好有效时不能同时声明偏好诊断');
    }
    final all = [
      for (final item in this.statusHud) ...[item, ...item.children],
    ];
    if (all.length > maxStatusHudItems ||
        all.map((item) => item.key).toSet().length != all.length) {
      throw const FormatException('NyxCard 状态 HUD 项过多或重复');
    }
  }

  /// 包含组标题的总节点数；分组最多一层。
  static const maxStatusHudItems = 64;
  static const maxStatusHudDiagnostics = 32;
  static const maxStatusHudTemplateCandidates = 4096;
  static const maxStatusHudTemplateVariables = 128;
  static const maxStatusHudTemplateBytes = 32 * 1024;
  static const maxStatusHudTemplateValueRunes = 512;
  static const maxStatusHudRenderedRunes = 1024;
  final List<NyxCardStatusHudItem> statusHud;

  /// 最多 32 条解码诊断；独立于可渲染内容，不改变 isEmpty 的既有语义。
  final List<NyxCardStatusHudDiagnostic> statusHudDiagnostics;
  final RulePack? rulePack;
  final NyxCardScriptBlueprint? script;
  final NyxCardPreferences? preferences;
  final NyxCardRulePackDiagnostic? rulePackDiagnostic;
  final NyxCardPreferencesDiagnostic? preferencesDiagnostic;
  final Map<String, Object?> nativeExtras;

  Iterable<NyxCardNativeDiagnostic> get diagnostics sync* {
    if (rulePackDiagnostic case final diagnostic?) yield diagnostic;
    if (preferencesDiagnostic case final diagnostic?) yield diagnostic;
    yield* statusHudDiagnostics;
  }

  bool get isEmpty =>
      statusHud.isEmpty &&
      rulePack == null &&
      script == null &&
      (preferences == null || preferences!.isEmpty);

  /// 保留旧叶项投影语义；条件与模板使用独立的未钳制标量快照。
  Map<String, Object?> stateFrom(Map<String, Object?> variables) => {
    for (final root in statusHud)
      for (final item in root.kind == NyxCardStatusHudItemKind.group
          ? root.children : [root])
        item.key: _safeValue(variables[item.key], item),
  };

  /// 只发布白名单显示数据，不把变量全集、规则包或模板传给插件控件。
  Map<String, Map<String, Object?>> presentationFrom(Map<String, Object?> variables) {
    final scalars = <String, Object?>{};
    var scalarBytes = 0;
    var candidatesLeft = maxStatusHudTemplateCandidates;

    void addScalar(String key, Object? rawValue) {
      if (scalars.containsKey(key)) return;
      if (candidatesLeft <= 0) return;
      candidatesLeft--;
      if (!_templateKey(key) || !_isScalar(rawValue)) return;
      if (scalars.length >= maxStatusHudTemplateVariables) return;
      final keyBytes = utf8.encode(key).length;
      final remaining = maxStatusHudTemplateBytes - scalarBytes - keyBytes;
      if (remaining <= 0) return;
      final value = rawValue is String
          ? _takeRunes(rawValue, maxStatusHudTemplateValueRunes)
          : rawValue;
      var valueBytes = value is String ? utf8.encode(value).length : 0;
      var boundedValue = value;
      if (valueBytes > remaining && value is String) {
        final clipped = StringBuffer();
        var clippedBytes = 0;
        for (final rune in value.runes) {
          final character = String.fromCharCode(rune);
          final runeBytes = utf8.encode(character).length;
          if (runeBytes > remaining - clippedBytes) break;
          clipped.write(character);
          clippedBytes += runeBytes;
        }
        valueBytes = clippedBytes;
        boundedValue = clipped.toString();
      }
      scalars[key] = boundedValue;
      scalarBytes += keyBytes + valueBytes;
    }

    // HUD 自身的读取键优先于其余模板变量，避免变量表顺序隐藏显示值。
    for (final root in statusHud) {
      final items = root.kind == NyxCardStatusHudItemKind.group
          ? root.children : [root];
      for (final item in items) {
        if (variables.containsKey(item.key)) {
          addScalar(item.key, variables[item.key]);
        }
      }
    }
    final variableIterator = variables.entries.iterator;
    while (candidatesLeft > 0 &&
        scalars.length < maxStatusHudTemplateVariables &&
        variableIterator.moveNext()) {
      final entry = variableIterator.current;
      addScalar(entry.key, entry.value);
    }
    return {
      for (final item in statusHud)
        item.key: ?_project(item, scalars),
    };
  }

  static Map<String, Object?>? _project(
    NyxCardStatusHudItem item,
    Map<String, Object?> variables,
  ) {
    final condition = item.visibleWhen;
    if (condition != null &&
        _templates.evaluate(_conditionSource(condition), variables) != 'visible') {
      return null;
    }
    if (item.kind == NyxCardStatusHudItemKind.group) {
      final children = [
        for (final child in item.children)
          ?_project(child, variables),
      ];
      if (children.isEmpty) return null;
      return {
        'key': item.key,
        'kind': 'group',
        'label': item.label,
        'children': children,
        'layout': item.layout.name,
        if (item.columns != null) 'columns': item.columns,
        'collapsible': item.collapsible,
        'initiallyExpanded': item.initiallyExpanded,
      };
    }
    if (item.kind == NyxCardStatusHudItemKind.divider) {
      return {
        'key': item.key,
        'kind': 'divider',
        'label': item.label,
      };
    }
    final value = _safeValue(variables[item.key], item);
    final text = item.template;
    final rendered = text == null ? null : _templates.evaluate(text, variables);
    final safeRendered = rendered == null
        ? null : _takeRunes(rendered, maxStatusHudRenderedRunes);
    final lower = item.min;
    final upper = item.max;
    NyxCardStatusHudTone? resolvedTone = item.tone;
    for (final rule in item.toneRules) {
      if (_templates.evaluate(_conditionSource(rule.when), variables) ==
          'visible') {
        resolvedTone = rule.tone;
        break;
      }
    }
    return {
      'key': item.key,
      'kind': item.kind.id,
      'label': item.label,
      'value': value,
      'displayText': text == null
          ? item.format?.display(value) ?? _displayScalar(value)
          : safeRendered == text && text.contains('<%') ? '—' : safeRendered,
      if (resolvedTone != null) 'tone': resolvedTone.id,
      if (item.kind == NyxCardStatusHudItemKind.bar &&
          value is num && lower != null && upper != null)
        'progress': ((value - lower) / (upper - lower)).clamp(0.0, 1.0),
    };
  }

  static Object? _safeValue(Object? value, NyxCardStatusHudItem item) {
    if (value is num && value.isFinite) {
      final lower = item.min;
      final upper = item.max;
      return lower != null && upper != null ? value.clamp(lower, upper) : value;
    }
    if (value is bool) return value;
    if (value is String) return String.fromCharCodes(value.runes.take(160));
    return null;
  }
}

final _controls = RegExp(r'[\x00-\x1f\x7f]');
final _textControls = RegExp(r'[\x00-\x08\x0b-\x1f\x7f]');
const _templates = TemplateEvaluator(
  maxNodes: 256,
  maxNesting: 24,
  maxInputBytes: 2048,
  maxOutputBytes: 2048,
);

String _conditionSource(String condition) =>
    '<% if ($condition) { %>visible<% } else { %>hidden<% } %>';

bool _validCondition(String condition) {
  final result = _templates.evaluate(_conditionSource(condition), const {});
  return result == 'visible' || result == 'hidden';
}

bool _validTemplate(String template) =>
    !template.contains('<%') || _templates.evaluate(template, const {}) != template;

bool _isScalar(Object? value) => value == null || value is bool ||
    value is String || (value is num && value.isFinite);

bool _templateKey(String key) => key.isNotEmpty && key.length <= 256 &&
    !key.contains(_controls) &&
    !const {'__proto__', 'constructor', 'prototype'}.contains(key);

String _takeRunes(String value, int limit) =>
    String.fromCharCodes(value.runes.take(limit));

String _displayScalar(Object? value) => switch (value) {
  String text => text,
  bool flag => flag ? '是' : '否',
  num number when number.isFinite => '$number',
  _ => '—',
};
