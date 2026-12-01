// 原生卡插件共用的 JSON 读取、文本裁剪与变量路径读写工具，不依赖 Flutter。
import 'dart:convert';

final _idPattern = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
final _keyPattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_.-]{0,127}$');
final _controls = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');

/// 卡片声明里的选项、角色与节点 ID。
bool isNativeCardId(Object? value) =>
    value is String && _idPattern.hasMatch(value);

/// 可写入会话变量的键或点分路径。
bool isNativeCardVariableKey(Object? value) =>
    value is String &&
    _keyPattern.hasMatch(value) &&
    !value.split('.').any(
      (part) =>
          part.isEmpty ||
          const {'__proto__', 'constructor', 'prototype'}.contains(part),
    );

/// 去首尾空白并限制长度；含控制字符或为空时返回 null。
String? readText(Object? value, int maxLength) {
  if (value is! String) return null;
  final text = value.trim();
  if (text.isEmpty || text.length > maxLength || _controls.hasMatch(text)) {
    return null;
  }
  return text;
}

Map<String, Object?>? readMap(Object? value) => value is Map
    ? {
        for (final entry in value.entries)
          if (entry.key is String) entry.key as String: entry.value,
      }
    : null;

List<Object?> readList(Object? value, int limit) =>
    value is List ? value.take(limit).toList() : const [];

int? readInt(Object? value, {int min = 0, int max = 1 << 30}) =>
    value is num && value.isFinite && value == value.roundToDouble()
    ? value.toInt().clamp(min, max)
    : null;

double? readNumber(Object? value) =>
    value is num && value.isFinite ? value.toDouble() : null;

/// 把配置值转为 JSON 安全的深拷贝；不可编码时返回 null。
Object? jsonCopy(Object? value) {
  try {
    return jsonDecode(jsonEncode(value));
  } on Object {
    return null;
  }
}

/// 优先按完整键读取，其次按点分路径逐层读取嵌套对象。
Object? readVariablePath(Map<String, Object?> variables, String path) {
  if (variables.containsKey(path)) return variables[path];
  Object? current = variables;
  for (final part in path.split('.')) {
    if (current is! Map || !current.containsKey(part)) return null;
    current = current[part];
  }
  return current;
}

/// 在可变副本上写入路径；[value] 为 null 时删除该键。
/// 完整键已存在或路径不含点时写顶层，否则逐层创建嵌套对象。
void writeVariablePath(
  Map<String, Object?> variables,
  String path,
  Object? value,
) {
  if (variables.containsKey(path) || !path.contains('.')) {
    value == null ? variables.remove(path) : variables[path] = value;
    return;
  }
  final parts = path.split('.');
  var current = variables;
  for (final part in parts.take(parts.length - 1)) {
    final next = current[part];
    if (next is Map<String, Object?>) {
      current = next;
    } else if (value == null) {
      return;
    } else {
      final created = <String, Object?>{};
      current[part] = created;
      current = created;
    }
  }
  value == null ? current.remove(parts.last) : current[parts.last] = value;
}

/// 变量值的简短展示文本。
String displayValue(Object? value) => switch (value) {
  null => '—',
  String text => text,
  bool flag => flag ? '是' : '否',
  num number when number.isFinite =>
    number == number.roundToDouble() ? '${number.toInt()}' : '$number',
  List<Object?> list => list.map(displayValue).join('、'),
  _ => jsonEncode(value),
};
