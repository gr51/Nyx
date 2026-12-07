// 从 Dart 权威方法词表生成 Android 传输目录，避免跨语言手写白名单漂移。
import 'dart:convert';
import 'dart:io';

import 'package:nyx/core/platform/compatibility/compatibility_method_catalog.dart';

void main(List<String> arguments) {
  final root = File.fromUri(Platform.script).parent.parent;
  final target = File(
    '${root.path}/android/app/src/main/kotlin/app/nyx/nyx/compatibility/CompatibilityMethodCatalog.kt',
  );
  final methods = CompatibilityMethodCatalog.androidTransportMethods.toList()
    ..sort();
  final source =
      '''// 从 Dart 兼容方法词表生成 Android 传输目录；运行 tool/generate_compatibility_method_catalog.dart 更新。
// GENERATED CODE - DO NOT MODIFY BY HAND.
package app.nyx.nyx.compatibility

internal object CompatibilityMethodCatalog {
    val methods: Set<String> = setOf(
${methods.map((method) => '        "$method",').join('\n')}
    )
}
''';
  // Node 测试直接提取 raw runtime；同步生产 generate() 注入的同一配置，不能另写别名表。
  final aliases = File(
    '${root.path}/test/features/tavern_helper_plugin/data/services/compatibility_method_aliases.generated.json',
  );
  final includeAliases = !arguments.contains('--production-only');
  final outputs = <File, String>{
    target: source,
    if (includeAliases)
      aliases:
          '${const JsonEncoder.withIndent('  ').convert(CompatibilityMethodCatalog.capabilityAliases)}\n',
  };
  for (final output in outputs.entries) {
    if (arguments.contains('--check')) {
      if (!output.key.existsSync() ||
          output.key.readAsStringSync().replaceAll('\r\n', '\n') !=
              output.value) {
        stderr.writeln(
          'Compatibility method catalog is out of date: ${output.key.path}',
        );
        exitCode = 1;
      }
    } else {
      output.key.writeAsStringSync(output.value);
    }
  }
  if (!arguments.contains('--check')) {
    stdout.writeln(
      'Generated ${methods.length} Android methods'
      '${includeAliases ? ' and the Node runtime alias fixture' : ''}.',
    );
  }
}
