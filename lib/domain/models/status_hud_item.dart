// 定义声明式状态 HUD 项、数值格式与条件色调，供原生卡蓝图与插件状态栏扩展共用。
import '../services/template_evaluator.dart';

/// 单张卡片或单个状态栏分组最多允许声明的状态项数量。
const maxStatusHudItems = 24;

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
          this.children.length > maxStatusHudItems ||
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

String _displayScalar(Object? value) => switch (value) {
  String text => text,
  bool flag => flag ? '是' : '否',
  num number when number.isFinite => '$number',
  _ => '—',
};
