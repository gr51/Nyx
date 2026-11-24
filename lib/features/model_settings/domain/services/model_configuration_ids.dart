// 为供应商和路由生成与显示名称无关的稳定随机身份。
import 'dart:math';

abstract final class ModelConfigurationIds {
  static String next(String prefix) {
    final random = Random.secure();
    final suffix = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return '$prefix-$suffix';
  }
}
