// 酒馆隔离门禁：清点核心代码中仍引用插件目录或 MVU 残留符号的 import，默认只报告，--strict 作为 CI 硬门禁。
import 'dart:io';

const _pluginDirs = {
  'features/native_card_plugins/',
};
const _compositionRoots = {
  'lib/app/di/',
  'lib/app/app.dart',
  // 内置目录是插件注册的唯一组合点。
  'lib/features/plugins/domain/services/builtin_native_plugin_catalog.dart',
};
/// MVU 符号只允许出现在会话变量领域；插件侧实现在预装 ESM 包内。
const _mvuSymbols = {
  'stat_data',
  'UpdateVariable',
  'mvu_patch_engine',
};

Future<void> main(List<String> args) async {
  final strict = args.contains('--strict');
  final root = Directory.fromUri(Platform.script).parent.parent;
  var leaks = 0;
  var mvu = 0;
  final report = <String>[];

  for (final file in _dartFiles(root, 'lib')) {
    final relative = file.path
        .substring(root.path.length + 1)
        .replaceAll(r'\', '/');
    final isCompositionRoot = _compositionRoots.any(
      (prefix) => relative.startsWith(prefix),
    );
    // 插件自身代码不属于核心：插件之间按依赖链互相引用是声明过的关系。
    final isPluginOwned = _pluginDirs.any(
      (dir) => relative.startsWith('lib/$dir'),
    );
    if (isPluginOwned) continue;
    for (final line in file.readAsLinesSync()) {
      final isImport = line.trimLeft().startsWith('import ');
      for (final dir in _pluginDirs) {
        if (isImport &&
            line.contains(dir) &&
            !isCompositionRoot &&
            !relative.startsWith('lib/$dir')) {
          leaks++;
          report.add('泄漏 $relative：$line');
        }
      }
      for (final symbol in _mvuSymbols) {
        if (line.contains(symbol) &&
            !relative.startsWith('lib/features/stories/domain/variables/')) {
          mvu++;
          report.add('MVU 残留 $relative：$line');
        }
      }
    }
  }

  stdout.writeln('酒馆隔离门禁：泄漏 $leaks 处，MVU 残留 $mvu 处。');
  for (final line in report) {
    stdout.writeln(line);
  }
  if (strict && (leaks != 0 || mvu != 0)) {
    stdout.writeln('--strict 模式：存在残留，门禁失败。');
    exitCode = 1;
  }
}

Iterable<File> _dartFiles(Directory root, String dir) sync* {
  final directory = Directory('${root.path}${Platform.pathSeparator}$dir');
  if (!directory.existsSync()) {
    return;
  }
  for (final entity in directory.listSync(recursive: true)) {
    if (entity is File && entity.path.endsWith('.dart')) {
      yield entity;
    }
  }
}
