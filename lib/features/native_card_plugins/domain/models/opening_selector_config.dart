// 开场选择插件的卡片配置模型：多维度开局选项、变量映射与开局设定片段的解析与校验。
import '../services/native_card_json.dart';

/// 单个开局选项；确认后写入 [variables]，并把 [prompt] 作为开局设定注入。
final class OpeningOption {
  const OpeningOption({
    required this.id,
    required this.label,
    this.description,
    this.variables = const {},
    this.prompt,
  });

  final String id;
  final String label;
  final String? description;

  /// 变量键（可为点分路径）到 JSON 值的映射。
  final Map<String, Object?> variables;
  final String? prompt;
}

/// 一个开局维度，例如身份、起始地点、路线或难度。
final class OpeningDimension {
  const OpeningDimension({
    required this.id,
    required this.label,
    required this.options,
    this.description,
    this.multiple = false,
    this.required = true,
    this.maxSelected,
    this.defaults = const [],
  });

  final String id;
  final String label;
  final String? description;
  final List<OpeningOption> options;
  final bool multiple;
  final bool required;

  /// 多选上限；单选恒为 1。
  final int? maxSelected;
  final List<String> defaults;

  int get limit => multiple ? (maxSelected ?? options.length) : 1;

  OpeningOption? option(String id) {
    for (final option in options) {
      if (option.id == id) return option;
    }
    return null;
  }
}

final class OpeningSelectorConfig {
  const OpeningSelectorConfig({
    required this.dimensions,
    this.title = '开场选择',
    this.description,
    this.selectionVariable = 'opening',
    this.promptHeader = '开局设定',
  });

  static const maxDimensions = 16;
  static const maxOptions = 32;

  final List<OpeningDimension> dimensions;
  final String title;
  final String? description;

  /// 确认后以 `{维度ID: [选项ID]}` 写入的会话变量。
  final String selectionVariable;
  final String promptHeader;

  OpeningDimension? dimension(String id) {
    for (final dimension in dimensions) {
      if (dimension.id == id) return dimension;
    }
    return null;
  }

  /// 无效配置抛出 [FormatException]，消息可直接展示给卡片作者。
  static OpeningSelectorConfig parse(Object? raw) {
    final json = readMap(raw) ?? (throw const FormatException('开场选择配置必须是对象'));
    final rawDimensions = json['dimensions'];
    if (rawDimensions is! List || rawDimensions.isEmpty) {
      throw const FormatException('开场选择至少需要一个维度');
    }
    if (rawDimensions.length > maxDimensions) {
      throw const FormatException('开场维度过多');
    }
    final seen = <String>{};
    final dimensions = [
      for (final item in rawDimensions) _dimension(item, seen),
    ];
    final selectionVariable = json['selectionVariable'] ?? 'opening';
    if (!isNativeCardVariableKey(selectionVariable)) {
      throw const FormatException('selectionVariable 无效');
    }
    return OpeningSelectorConfig(
      dimensions: List.unmodifiable(dimensions),
      title: readText(json['title'], 40) ?? '开场选择',
      description: readText(json['description'], 400),
      selectionVariable: selectionVariable as String,
      promptHeader: readText(json['promptHeader'], 40) ?? '开局设定',
    );
  }

  static OpeningDimension _dimension(Object? raw, Set<String> seen) {
    final json = readMap(raw) ?? (throw const FormatException('开场维度必须是对象'));
    final id = json['id'];
    final label = readText(json['label'], 40);
    if (!isNativeCardId(id) || !seen.add(id as String) || label == null) {
      throw const FormatException('开场维度缺少唯一 id 或 label');
    }
    final rawOptions = json['options'];
    if (rawOptions is! List || rawOptions.isEmpty || rawOptions.length > maxOptions) {
      throw FormatException('维度 $id 的选项数量需在 1 到 $maxOptions 之间');
    }
    final optionIds = <String>{};
    final options = [
      for (final item in rawOptions) _option(id, item, optionIds),
    ];
    final mode = json['mode'] ?? 'single';
    if (mode != 'single' && mode != 'multiple') {
      throw FormatException('维度 $id 的 mode 只能是 single 或 multiple');
    }
    final multiple = mode == 'multiple';
    final max = json.containsKey('max')
        ? readInt(json['max'], min: 1, max: options.length) ??
              (throw FormatException('维度 $id 的 max 无效'))
        : null;
    final defaults = [
      for (final value in readList(json['defaults'], options.length))
        if (value is String && optionIds.contains(value)) value,
    ];
    final limit = multiple ? (max ?? options.length) : 1;
    return OpeningDimension(
      id: id,
      label: label,
      description: readText(json['description'], 200),
      options: List.unmodifiable(options),
      multiple: multiple,
      required: json['required'] != false,
      maxSelected: max,
      defaults: List.unmodifiable(defaults.take(limit)),
    );
  }

  static OpeningOption _option(String dimension, Object? raw, Set<String> seen) {
    final json = readMap(raw) ?? (throw const FormatException('开场选项必须是对象'));
    final id = json['id'];
    final label = readText(json['label'], 40);
    if (!isNativeCardId(id) || !seen.add(id as String) || label == null) {
      throw FormatException('维度 $dimension 的选项缺少唯一 id 或 label');
    }
    final variables = <String, Object?>{};
    final rawVariables = json['variables'];
    if (rawVariables != null) {
      final map = readMap(rawVariables) ??
          (throw FormatException('选项 $dimension.$id 的 variables 必须是对象'));
      if (map.length > 32) throw FormatException('选项 $dimension.$id 的变量过多');
      for (final entry in map.entries) {
        if (!isNativeCardVariableKey(entry.key)) {
          throw FormatException('选项 $dimension.$id 的变量键无效：${entry.key}');
        }
        variables[entry.key] = jsonCopy(entry.value);
      }
    }
    final prompt = json['prompt'];
    if (prompt != null && readText(prompt, 2000) == null) {
      throw FormatException('选项 $dimension.$id 的 prompt 无效或超过 2000 字');
    }
    return OpeningOption(
      id: id,
      label: label,
      description: readText(json['description'], 200),
      variables: Map.unmodifiable(variables),
      prompt: readText(prompt, 2000),
    );
  }
}
