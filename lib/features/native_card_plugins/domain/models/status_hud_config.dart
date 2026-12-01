// 增强状态栏插件的声明式节点树模型：七种交互原语节点、紧凑条目与变量绑定的解析与校验。
import '../services/native_card_json.dart';

enum StatusHudNodeKind {
  statBar('statBar'),
  keyValueGrid('keyValueGrid'),
  badgeRow('badgeRow'),
  choiceChips('choiceChips'),
  actionButton('actionButton'),
  collapsible('collapsible'),
  inventoryGrid('inventoryGrid');

  const StatusHudNodeKind(this.id);
  final String id;

  static StatusHudNodeKind? tryParse(Object? raw) {
    for (final value in values) {
      if (value.id == raw) return value;
    }
    return null;
  }
}

/// 网格或徽章行中的单项；[key] 为空时只显示静态 [label]。
final class StatusHudField {
  const StatusHudField({required this.label, this.key});
  final String label;
  final String? key;
}

/// ChoiceChips 的单个选项；[value] 为写入变量的 JSON 标量。
final class StatusHudChoice {
  const StatusHudChoice({required this.label, required this.value});
  final String label;
  final Object value;
}

/// ActionButton 的数值增量，可选上下界。
final class StatusHudIncrement {
  const StatusHudIncrement({required this.by, this.min, this.max});
  final double by;
  final double? min;
  final double? max;
}

final class StatusHudNode {
  const StatusHudNode({
    required this.kind,
    this.label,
    this.key,
    this.min = 0,
    this.max,
    this.maxKey,
    this.fields = const [],
    this.choices = const [],
    this.multiple = false,
    this.set = const {},
    this.add = const {},
    this.toggle = const [],
    this.event,
    this.iconName,
    this.children = const [],
    this.initiallyExpanded = true,
  });

  final StatusHudNodeKind kind;
  final String? label;

  /// statBar 数值、badgeRow 列表、choiceChips 目标、inventoryGrid 物品的变量键。
  final String? key;
  final double min;
  final double? max;
  final String? maxKey;
  final List<StatusHudField> fields;
  final List<StatusHudChoice> choices;
  final bool multiple;

  /// actionButton：直接写入、数值增量、布尔翻转与插件事件。
  final Map<String, Object?> set;
  final Map<String, StatusHudIncrement> add;
  final List<String> toggle;
  final String? event;
  final String? iconName;
  final List<StatusHudNode> children;
  final bool initiallyExpanded;

  /// 节点读取过的全部变量键，用于紧凑条和刷新判断。
  Iterable<String> get boundKeys sync* {
    if (key case final value?) yield value;
    if (maxKey case final value?) yield value;
    for (final field in fields) {
      if (field.key case final value?) yield value;
    }
    for (final child in children) {
      yield* child.boundKeys;
    }
  }
}

/// 顶栏紧凑条目：有上限时显示进度条，否则显示数值。
final class StatusHudCompactItem {
  const StatusHudCompactItem({
    required this.label,
    required this.key,
    this.min = 0,
    this.max,
    this.maxKey,
  });
  final String label;
  final String key;
  final double min;
  final double? max;
  final String? maxKey;
}

final class StatusHudConfig {
  const StatusHudConfig({
    required this.nodes,
    this.title = '状态',
    this.compact = const [],
  });

  static const maxNodes = 128;
  static const maxDepth = 4;
  static const maxCompact = 6;

  final String title;
  final List<StatusHudCompactItem> compact;
  final List<StatusHudNode> nodes;

  static StatusHudConfig parse(Object? raw) {
    final json = readMap(raw) ?? (throw const FormatException('状态栏配置必须是对象'));
    final budget = _Budget();
    final rawNodes = json['nodes'];
    if (rawNodes is! List || rawNodes.isEmpty) {
      throw const FormatException('状态栏至少需要一个节点');
    }
    final nodes = [for (final item in rawNodes) _node(item, budget, 1, 'nodes')];
    final rawCompact = json['compact'];
    final compact = <StatusHudCompactItem>[];
    if (rawCompact != null) {
      if (rawCompact is! List || rawCompact.length > maxCompact) {
        throw const FormatException('compact 最多 $maxCompact 项');
      }
      for (final item in rawCompact) {
        final map = readMap(item);
        final label = readText(map?['label'], 16);
        final key = map?['key'];
        if (map == null || label == null || !isNativeCardVariableKey(key)) {
          throw const FormatException('compact 条目需要 label 与 key');
        }
        final maxKey = map['maxKey'];
        if (maxKey != null && !isNativeCardVariableKey(maxKey)) {
          throw const FormatException('compact 条目的 maxKey 无效');
        }
        compact.add(StatusHudCompactItem(
          label: label,
          key: key as String,
          min: readNumber(map['min']) ?? 0,
          max: readNumber(map['max']),
          maxKey: maxKey as String?,
        ));
      }
    }
    return StatusHudConfig(
      title: readText(json['title'], 40) ?? '状态',
      compact: List.unmodifiable(compact),
      nodes: List.unmodifiable(nodes),
    );
  }

  static StatusHudNode _node(Object? raw, _Budget budget, int depth, String path) {
    if (++budget.used > maxNodes) throw const FormatException('状态栏节点过多');
    final json = readMap(raw) ?? (throw FormatException('$path 必须是对象'));
    final kind = StatusHudNodeKind.tryParse(json['kind']) ??
        (throw FormatException('$path 的 kind 不受支持：${json['kind']}'));
    final label = readText(json['label'], 40);
    String? key() {
      final value = json['key'];
      if (value == null) return null;
      if (!isNativeCardVariableKey(value)) throw FormatException('$path 的 key 无效');
      return value as String;
    }

    String requiredKey() => key() ?? (throw FormatException('$path 需要 key'));
    String requiredLabel() => label ?? (throw FormatException('$path 需要 label'));

    switch (kind) {
      case StatusHudNodeKind.statBar:
        final maxKey = json['maxKey'];
        final max = readNumber(json['max']);
        if (maxKey != null && !isNativeCardVariableKey(maxKey)) {
          throw FormatException('$path 的 maxKey 无效');
        }
        if (max == null && maxKey == null) {
          throw FormatException('$path 需要 max 或 maxKey');
        }
        return StatusHudNode(
          kind: kind,
          label: requiredLabel(),
          key: requiredKey(),
          min: readNumber(json['min']) ?? 0,
          max: max,
          maxKey: maxKey as String?,
        );
      case StatusHudNodeKind.keyValueGrid:
        final fields = _fields(json['items'], path, requireKey: true);
        if (fields.isEmpty) throw FormatException('$path 需要 items');
        return StatusHudNode(kind: kind, label: label, fields: fields);
      case StatusHudNodeKind.badgeRow:
        final fields = _fields(json['items'], path, requireKey: false);
        final bound = key();
        if (fields.isEmpty && bound == null) {
          throw FormatException('$path 需要 key 或 items');
        }
        return StatusHudNode(kind: kind, label: label, key: bound, fields: fields);
      case StatusHudNodeKind.choiceChips:
        final rawOptions = json['options'];
        if (rawOptions is! List || rawOptions.isEmpty || rawOptions.length > 24) {
          throw FormatException('$path 需要 1 到 24 个 options');
        }
        final choices = <StatusHudChoice>[];
        for (final item in rawOptions) {
          final map = readMap(item);
          final value = map?['value'];
          final text = readText(map?['label'], 24);
          if (text == null ||
              (value is! String && value is! num && value is! bool) ||
              (value is num && !value.isFinite)) {
            throw FormatException('$path 的选项需要 label 与标量 value');
          }
          choices.add(StatusHudChoice(label: text, value: value as Object));
        }
        return StatusHudNode(
          kind: kind,
          label: requiredLabel(),
          key: requiredKey(),
          choices: List.unmodifiable(choices),
          multiple: json['multiple'] == true,
        );
      case StatusHudNodeKind.actionButton:
        final set = <String, Object?>{};
        for (final entry in (readMap(json['set']) ?? const {}).entries) {
          if (!isNativeCardVariableKey(entry.key)) {
            throw FormatException('$path 的 set 键无效');
          }
          set[entry.key] = jsonCopy(entry.value);
        }
        final add = <String, StatusHudIncrement>{};
        for (final entry in (readMap(json['add']) ?? const {}).entries) {
          final spec = entry.value;
          final map = readMap(spec);
          final by = readNumber(map == null ? spec : map['by']);
          if (!isNativeCardVariableKey(entry.key) || by == null) {
            throw FormatException('$path 的 add 条目无效');
          }
          add[entry.key] = StatusHudIncrement(
            by: by,
            min: readNumber(map?['min']),
            max: readNumber(map?['max']),
          );
        }
        final toggle = [
          for (final value in readList(json['toggle'], 16))
            isNativeCardVariableKey(value)
                ? value as String
                : throw FormatException('$path 的 toggle 键无效'),
        ];
        final event = json['event'];
        if (event != null &&
            (event is! String || !RegExp(r'^[a-zA-Z0-9_.-]{1,64}$').hasMatch(event))) {
          throw FormatException('$path 的 event 无效');
        }
        if (set.isEmpty && add.isEmpty && toggle.isEmpty && event == null) {
          throw FormatException('$path 需要 set、add、toggle 或 event');
        }
        return StatusHudNode(
          kind: kind,
          label: requiredLabel(),
          set: Map.unmodifiable(set),
          add: Map.unmodifiable(add),
          toggle: List.unmodifiable(toggle),
          event: event as String?,
          iconName: readText(json['icon'], 24),
        );
      case StatusHudNodeKind.collapsible:
        if (depth >= maxDepth) throw FormatException('$path 嵌套过深');
        final rawChildren = json['children'];
        if (rawChildren is! List || rawChildren.isEmpty) {
          throw FormatException('$path 需要 children');
        }
        return StatusHudNode(
          kind: kind,
          label: requiredLabel(),
          initiallyExpanded: json['initiallyExpanded'] != false,
          children: List.unmodifiable([
            for (var i = 0; i < rawChildren.length; i++)
              _node(rawChildren[i], budget, depth + 1, '$path.children[$i]'),
          ]),
        );
      case StatusHudNodeKind.inventoryGrid:
        return StatusHudNode(kind: kind, label: label, key: requiredKey());
    }
  }

  static List<StatusHudField> _fields(
    Object? raw,
    String path, {
    required bool requireKey,
  }) {
    if (raw == null) return const [];
    if (raw is! List || raw.length > 24) throw FormatException('$path 的 items 最多 24 项');
    return List.unmodifiable([
      for (final item in raw)
        () {
          final map = readMap(item);
          final label = readText(map?['label'], 24);
          final key = map?['key'];
          if (label == null ||
              (key == null && requireKey) ||
              (key != null && !isNativeCardVariableKey(key))) {
            throw FormatException('$path 的 items 需要 label${requireKey ? ' 与 key' : ''}');
          }
          return StatusHudField(label: label, key: key as String?);
        }(),
    ]);
  }
}

final class _Budget {
  int used = 0;
}
