// 生成与映射键顺序无关的变量操作摘要，不暴露变量值或地址。
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../domain/variables/variable_address.dart';
import '../../domain/variables/variable_values.dart';
import '../../domain/variables/variable_write_port.dart';

String variableOperationDigest(VariableWriteOperation operation) =>
    variableTableDigest(operation.address, operation.values);

/// Identity/revision are compared separately, not included in the value digest.
String variableTableDigest(VariableAddress address, VariableValues values) => sha256
    .convert(utf8.encode(jsonEncode([
      address.scope.name,
      address.ownerId,
      address.messageId,
      address.swipeId,
      _canonical(values.entries),
    ])))
    .toString();

Object? _canonical(Object? value) {
  if (value is Map<String, Object?>) {
    final keys = value.keys.toList()..sort();
    return {for (final key in keys) key: _canonical(value[key])};
  }
  if (value is List<Object?>) {
    return [for (final child in value) _canonical(child)];
  }
  return value;
}
