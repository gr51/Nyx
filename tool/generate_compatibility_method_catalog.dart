// 从 Dart 权威方法词表生成 Android 传输目录，避免跨语言手写白名单漂移。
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
  final outputs = <File, String>{target: source};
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
    stdout.writeln('Generated ${methods.length} Android methods.');
  }
}
