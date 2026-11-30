// 定义只读 NyxCard 原生 HUD、分组与有界模板投影，不执行卡内脚本或规则动作。
import '../../../../domain/services/template_evaluator.dart';
import '../../../rules/domain/models/rule_definition.dart';

/// 数值格式仅控制显示；不改变变量原值或进度计算。
final class NyxCardStatusHudFormat {
  NyxCardStatusHudFormat({this.decimalPlaces, this.prefix = '', this.suffix = ''}) {
    if ((decimalPlaces != null && (decimalPlaces! < 0 || decimalPlaces! > 6)) ||
        prefix.length > 24 || suffix.length > 24 ||
        prefix.contains(_controls) || suffix.contains(_controls)) {
      throw const FormatException('NyxCard 状态数值格式无效');
    }
  }

  final int? decimalPlaces;
  final String prefix;
  final String suffix;

  String display(Object? value) {
    if (value == null) return '—';
    final digits = decimalPlaces;
    final text = value is num && digits != null
        ? value.toStringAsFixed(digits)
        : _displayScalar(value);
    return '$prefix$text$suffix';
  }

  Map<String, Object?> toJson() => {
    if (decimalPlaces != null) 'decimalPlaces': decimalPlaces,
    if (prefix.isNotEmpty) 'prefix': prefix,
    if (suffix.isNotEmpty) 'suffix': suffix,
  };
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
    Iterable<NyxCardStatusHudItem> children = const [],
    this.layout = NyxCardStatusHudLayout.column,
    this.collapsible = false,
    this.initiallyExpanded = true,
  }) : children = List.unmodifiable(children) {
    final lower = min;
    final upper = max;
    if (!isValidKey(key) ||
        label.trim().isEmpty || label.length > 80 || label.contains(_controls) ||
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
    if (kind == NyxCardStatusHudItemKind.group) {
      if (this.children.isEmpty ||
          this.children.length > NyxCardNativeBlueprint.maxStatusHudItems ||
          this.children.any((child) => child.kind == NyxCardStatusHudItemKind.group) ||
          format != null) {
        throw const FormatException('NyxCard 状态分组无效');
      }
    } else if (this.children.isNotEmpty || collapsible || !initiallyExpanded ||
        layout != NyxCardStatusHudLayout.column) {
      throw const FormatException('NyxCard 状态叶项不能声明分组布局');
    }
    if (kind == NyxCardStatusHudItemKind.text && format != null) {
      throw const FormatException('NyxCard 文本状态项不能声明数值格式');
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
  final List<NyxCardStatusHudItem> children;
  final NyxCardStatusHudLayout layout;
  final bool collapsible;
  final bool initiallyExpanded;

  Map<String, Object?> toJson() => {
    'key': key,
    'label': label,
    'kind': kind.id,
    if (min != null) 'min': min,
    if (max != null) 'max': max,
    if (visibleWhen != null) 'visibleWhen': visibleWhen,
    if (template != null) 'template': template,
    if (format != null) 'format': format!.toJson(),
    if (kind == NyxCardStatusHudItemKind.group) ...{
      'children': children.map((child) => child.toJson()).toList(growable: false),
      'layout': layout.name,
      'collapsible': collapsible,
      'initiallyExpanded': initiallyExpanded,
    },
  };
}

enum NyxCardStatusHudItemKind {
  value('value'), bar('bar'), badge('badge'), text('text'), group('group');

  const NyxCardStatusHudItemKind(this.id);
  final String id;

  static NyxCardStatusHudItemKind? tryParse(Object? raw) => switch (raw) {
    'value' => value,
    'bar' => bar,
    'badge' => badge,
    'text' => text,
    'group' => group,
    _ => null,
  };
}

enum NyxCardStatusHudLayout { column, wrap }

/// HUD 解码问题只描述位置和原因，不携带原始节点或会话变量。
final class NyxCardStatusHudDiagnostic {
  NyxCardStatusHudDiagnostic({
    required this.code,
    required String path,
    required String message,
  }) : path = String.fromCharCodes(path.runes.take(160)),
       message = String.fromCharCodes(message.runes.take(160));

  final NyxCardStatusHudDiagnosticCode code;

  /// 文档位置，例如 card.native.statusHud[0].children[1]。
  final String path;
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

/// 原生卡只读视图与规则包分别携带；读取 HUD 不执行 rulePack。
final class NyxCardNativeBlueprint {
  NyxCardNativeBlueprint(
    Iterable<NyxCardStatusHudItem> statusHud, {
    RulePack? rulePack,
    Iterable<NyxCardStatusHudDiagnostic> statusHudDiagnostics = const [],
  }) : statusHud = List.unmodifiable(statusHud),
       statusHudDiagnostics = List.unmodifiable(
         statusHudDiagnostics.take(maxStatusHudDiagnostics),
       ),
       rulePack = rulePack?.frozenCopy() {
    final all = [
      for (final item in this.statusHud) ...[item, ...item.children],
    ];
    if (all.length > maxStatusHudItems ||
        all.map((item) => item.key).toSet().length != all.length) {
      throw const FormatException('NyxCard 状态 HUD 项过多或重复');
    }
  }

  /// 包含组标题的总节点数；分组最多一层。
  static const maxStatusHudItems = 24;
  static const maxStatusHudDiagnostics = 32;
  final List<NyxCardStatusHudItem> statusHud;

  /// 最多 32 条解码诊断；独立于可渲染内容，不改变 isEmpty 的既有语义。
  final List<NyxCardStatusHudDiagnostic> statusHudDiagnostics;
  final RulePack? rulePack;

  bool get isEmpty => statusHud.isEmpty && rulePack == null;

  /// 保留旧叶项投影语义；条件与模板使用独立的未钳制标量快照。
  Map<String, Object?> stateFrom(Map<String, Object?> variables) => {
    for (final root in statusHud)
      for (final item in root.kind == NyxCardStatusHudItemKind.group
          ? root.children : [root])
        item.key: _safeValue(variables[item.key], item),
  };

  /// 只发布白名单显示数据，不把变量全集、规则包或模板传给插件控件。
  Map<String, Map<String, Object?>> presentationFrom(Map<String, Object?> variables) {
    final scalars = <String, Object?>{
      for (final entry in variables.entries)
        if (_templateKey(entry.key) && _isScalar(entry.value))
          entry.key: entry.value,
    };
    return {
      for (final item in statusHud)
        if (_project(item, scalars) case final metadata?) item.key: metadata,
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
          if (_project(child, variables) case final metadata?) metadata,
      ];
      if (children.isEmpty) return null;
      return {
        'key': item.key,
        'kind': 'group',
        'label': item.label,
        'children': children,
        'layout': item.layout.name,
        'collapsible': item.collapsible,
        'initiallyExpanded': item.initiallyExpanded,
      };
    }
    final value = _safeValue(variables[item.key], item);
    final text = item.template;
    final rendered = text == null ? null : _templates.evaluate(text, variables);
    final lower = item.min;
    final upper = item.max;
    return {
      'key': item.key,
      'kind': item.kind.id,
      'label': item.label,
      'value': value,
      'displayText': text == null
          ? item.format?.display(value) ?? _displayScalar(value)
          : rendered == text && text.contains('<%') ? '—' : rendered,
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

String _displayScalar(Object? value) => switch (value) {
  String text => text,
  bool flag => flag ? '是' : '否',
  num number when number.isFinite => '$number',
  _ => '—',
};
