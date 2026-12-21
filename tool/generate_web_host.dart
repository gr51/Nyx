// 运行已锁定的 Pigeon 并统一生成产物的行尾空白，避免手改生成代码或重复产生空白差异。
import 'dart:io';

const _generatedPaths = [
  'lib/core/platform/generated/web_host.g.dart',
  'android/app/src/main/kotlin/app/nyx/nyx/webview/WebHostApi.g.kt',
];

String normalizePigeonOutput(String source) =>
    source.replaceAll(RegExp(r'[ \t]+(?=\r?$)', multiLine: true), '');

Future<void> main() async {
  final root = File.fromUri(Platform.script).parent.parent;
  final generator = await Process.start(
    Platform.resolvedExecutable,
    ['run', 'pigeon', '--input', 'pigeons/web_host.dart'],
    workingDirectory: root.path,
    mode: ProcessStartMode.inheritStdio,
  );
  final result = await generator.exitCode;
  if (result != 0) {
    exitCode = result;
    return;
  }

  for (final path in _generatedPaths) {
    final file = File.fromUri(root.uri.resolve(path));
    final generated = await file.readAsString();
    final normalized = normalizePigeonOutput(generated);
    if (normalized != generated) {
      await file.writeAsString(normalized);
    }
  }
}
