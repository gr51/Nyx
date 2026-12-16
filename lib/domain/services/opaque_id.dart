// 生成与显示名称无关的随机身份，改名不会改变引用关系。
import 'dart:math';

/// A new 128-bit identifier written as 32 lower-case hex digits.
String newOpaqueId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}
