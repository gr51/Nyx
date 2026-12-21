// 将应用级依赖和可重建的外壳所有者提供给 Flutter 路由子树。
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_dependencies.dart';
import 'app_shell_scope.dart';

final appDependenciesProvider = Provider<AppDependencies>(
  (ref) => throw StateError('AppDependencies must be provided by NyxApp'),
  dependencies: const [],
);

final appShellProvider = Provider<AppShellScope>(
  (ref) => throw StateError('AppShellScope must be provided by NyxApp'),
  dependencies: const [],
);
