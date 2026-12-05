// 盘点第三阶段通道源码，并提供显式执行的纯 Dart 端口边界及 Pigeon 双端字节门禁。
import 'dart:convert';
import 'dart:io';

import 'generate_web_host.dart' show normalizePigeonOutput;

const _contracts = <String, List<String>>{
  'pigeons/web_host.dart': [
    'lib/core/platform/generated/web_host.g.dart',
    'android/app/src/main/kotlin/app/nyx/nyx/webview/WebHostApi.g.kt',
  ],
  'pigeons/local_documents.dart': [
    'lib/core/platform/generated/local_documents.g.dart',
    'android/app/src/main/kotlin/app/nyx/nyx/documents/LocalDocumentsApi.g.kt',
  ],
};
const _ports = [
  'lib/core/platform/web_host_port.dart',
  'lib/core/platform/web_host_lifecycle.dart',
  'lib/core/platform/local_document_port.dart',
  'lib/core/storage/database_driver_port.dart',
];
const _transportSymbols = {
  'MethodChannel', 'EventChannel', 'BasicMessageChannel',
  'PlatformViewsService', 'BinaryMessenger', 'StandardMessageCodec',
};
const _pureSdk = {
  'dart:async', 'dart:collection', 'dart:convert', 'dart:math',
  'dart:typed_data', 'dart:core',
};

Future<void> main(List<String> args) async {
  if (args.length != 1 || !{'inventory', 'ports', 'pigeon'}.contains(args.single)) {
    stderr.writeln('用法：dart tool/phase_three_source_inventory.dart inventory|ports|pigeon');
    exitCode = 64;
    return;
  }
  final root = File.fromUri(Platform.script).parent.parent;
  final gate = _Gate(root);
  try {
    // 根目录由脚本位置决定；不读取工作区外的用户文档或运行时资料。
    if (!gate.regular('pubspec.yaml') || !gate.regular('pubspec.lock')) {
      gate.fail('missing-project-input');
    } else {
      switch (args.single) {
        case 'inventory':
          gate.inventory();
        case 'ports':
          gate.checkPorts();
        case 'pigeon':
          await gate.checkPigeon();
      }
    }
  } catch (_) {
    // 不输出原始异常、绝对路径或第三方进程日志。
    gate.fail('source-check-failed');
  }
  if (gate.failures > 0) exitCode = 1;
}

final class _Gate {
  _Gate(this.root);
  final Directory root;
  int failures = 0;

  File file(String path) => File.fromUri(root.uri.resolve(path));

  bool regular(String path) {
    var current = root.path;
    for (final segment in path.split('/')) {
      if (segment.isEmpty || segment == '..' || segment == '.') return false;
      current = '$current${Platform.pathSeparator}$segment';
      final type = FileSystemEntity.typeSync(current, followLinks: false);
      if (type == FileSystemEntityType.link || type == FileSystemEntityType.notFound) {
        return false;
      }
    }
    return FileSystemEntity.typeSync(current, followLinks: false) ==
        FileSystemEntityType.file;
  }

  void fail(String code, [String? path]) {
    failures++;
    stderr.writeln('FAIL $code${path == null ? '' : ' $path'}');
  }

  List<String> sources(String directory, String extension) {
    final result = <String>[];
    void visit(String relative) {
      final target = Directory.fromUri(root.uri.resolve('$relative/'));
      if (FileSystemEntity.typeSync(target.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        fail('missing-source-directory', relative);
        return;
      }
      for (final entity in target.listSync(followLinks: false)) {
        final name = entity.uri.pathSegments.where((s) => s.isNotEmpty).last;
        final path = '$relative/$name';
        final type = FileSystemEntity.typeSync(entity.path, followLinks: false);
        if (type == FileSystemEntityType.link) {
          fail('source-link-not-allowed', path);
        } else if (type == FileSystemEntityType.directory) {
          visit(path);
        } else if (type == FileSystemEntityType.file && name.endsWith(extension)) {
          result.add(path);
        }
      }
    }
    visit(directory);
    return result..sort();
  }

  List<_Token> tokens(String path) {
    if (!regular(path)) {
      fail('missing-source', path);
      return const [];
    }
    try {
      return _tokens(file(path).readAsStringSync());
    } on FormatException {
      fail('source-tokenization-failed', path);
      return const [];
    }
  }

  void inventory() {
    final dart = sources('lib', '.dart');
    final kotlin = sources('android/app/src/main/kotlin', '.kt');
    stdout.writeln('source-files dart=${dart.length} kotlin=${kotlin.length}');
    for (final path in dart) {
      final found = tokens(path)
          .where((token) => !token.string && _transportSymbols.contains(token.text))
          .map((token) => token.text).toSet().toList()..sort();
      if (found.isNotEmpty) stdout.writeln('transport $path ${found.join(',')}');
    }
    for (final entry in _contracts.entries) {
      stdout.writeln('contract ${entry.key} ${regular(entry.key) ? 'present' : 'missing'}');
      for (final path in entry.value) {
        stdout.writeln('artifact $path ${regular(path) ? 'present' : 'missing'}');
      }
    }
    stdout.writeln('inventory-only: 文件存在不代表适配器已注册或生产调用已迁移。');
  }

  void checkPorts() {
    final visited = <String>{};
    void visitPure(String path) {
      if (!visited.add(path)) return;
      final source = tokens(path);
      if (source.any((t) => !t.string && _transportSymbols.contains(t.text))) {
        fail('transport-in-port', path);
      }
      for (final uri in _directives(source)) {
        if (uri.startsWith('dart:')) {
          if (!_pureSdk.contains(uri)) fail('platform-sdk-in-port', path);
        } else if (uri.startsWith('package:') && !uri.startsWith('package:nyx/')) {
          // 当前端口投影依赖 crypto 的纯 Dart 摘要；其他依赖需明确审查。
          if (uri != 'package:crypto/crypto.dart') fail('unreviewed-package-in-port', path);
        } else {
          final target = _localTarget(path, uri);
          if (target == null || target.contains('/generated/') ||
              target.endsWith('.g.dart')) {
            fail('invalid-port-dependency', path);
          } else {
            visitPure(target);
          }
        }
      }
    }
    for (final path in _ports) {
      visitPure(path);
    }
    for (final path in sources('lib', '.dart')) {
      final source = tokens(path);
      if (path.startsWith('lib/core/platform/')) continue;
      if (source.any((t) => !t.string && _transportSymbols.contains(t.text))) {
        fail('transport-outside-platform-adapter', path);
      }
      for (final uri in _directives(source)) {
        final target = _localTarget(path, uri);
        if (target != null && target.startsWith('lib/core/platform/generated/')) {
          fail('pigeon-dto-outside-platform-adapter', path);
        }
      }
    }
    if (failures == 0) stdout.writeln('PASS ports pure-files=${visited.length}');
  }

  Future<void> checkPigeon() async {
    // 缺产物立即失败，不能先生成再把“没有可比较基线”当成通过。
    for (final entry in _contracts.entries) {
      for (final path in [entry.key, ...entry.value]) {
        if (!regular(path) || file(path).lengthSync() == 0) fail('missing-pigeon-input-or-artifact', path);
      }
    }
    if (failures != 0) return;
    for (final entry in _contracts.entries) {
      final source = tokens(entry.key);
      for (var i = 0; i < source.length; i++) {
        final token = source[i];
        if (token.string || i + 1 >= source.length || source[i + 1].text != ':') continue;
        if (token.text == 'dartOut' || token.text == 'kotlinOut') {
          final expected = entry.value[token.text == 'dartOut' ? 0 : 1];
          if (i + 2 >= source.length || !source[i + 2].string || source[i + 2].text != expected) {
            fail('pigeon-output-contract-changed', entry.key);
          }
        } else if (token.text.endsWith('Out') || token.text == 'basePath' ||
            token.text == 'copyrightHeader' || token.text == 'appDirectory' ||
            ((token.text == 'useJni' || token.text == 'useFfi') &&
                i + 2 < source.length && source[i + 2].text != 'false')) {
          fail('unsupported-pigeon-generation-option', entry.key);
        }
      }
    }
    if (failures != 0) return;
    if (!regular('.dart_tool/package_config.json')) {
      fail('missing-package-config');
      return;
    }
    final lock = file('pubspec.lock').readAsStringSync();
    final section = RegExp(r'^  pigeon:\r?\n(?:(?:    .*|)\r?\n)*', multiLine: true)
        .firstMatch(lock)?.group(0);
    if (section == null || !RegExp(r'^    version: "30\.0\.4"\r?$', multiLine: true).hasMatch(section)) {
      fail('pigeon-lock-version-mismatch');
      return;
    }
    final configFile = file('.dart_tool/package_config.json');
    final config = jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
    final packages = config['packages'] as List<dynamic>;
    Uri? pigeonRoot;
    for (final raw in packages) {
      final package = raw as Map<String, dynamic>;
      final resolved = Directory.fromUri(
        configFile.uri.resolve(package['rootUri'] as String),
      ).uri;
      package['rootUri'] = resolved.toString();
      if (package['name'] == 'pigeon') pigeonRoot = resolved;
    }
    if (pigeonRoot == null) {
      fail('pigeon-not-resolved');
      return;
    }
    final executable = File.fromUri(pigeonRoot.resolve('bin/pigeon.dart'));
    final pigeonPubspec = File.fromUri(pigeonRoot.resolve('pubspec.yaml'));
    if (!executable.existsSync() || !pigeonPubspec.existsSync() ||
        !RegExp(r'^version:[ \t]*30\.0\.4[ \t]*(?:#[^\r\n]*)?\r?$', multiLine: true)
            .hasMatch(pigeonPubspec.readAsStringSync())) {
      fail('resolved-pigeon-version-mismatch');
      return;
    }
    // 使用全新临时镜像，保持相对输出路径；生成器从不覆盖工作区产物。
    final scratch = Directory.systemTemp.createTempSync('nyx-phase-three-');
    try {
      void copyInput(String path) {
        final output = File.fromUri(scratch.uri.resolve(path));
        output.parent.createSync(recursive: true);
        file(path).copySync(output.path);
      }
      copyInput('pubspec.yaml');
      copyInput('pubspec.lock');
      for (final path in _contracts.keys) {
        copyInput(path);
      }
      final scratchConfig = File.fromUri(scratch.uri.resolve('.dart_tool/package_config.json'));
      scratchConfig.parent.createSync(recursive: true);
      scratchConfig.writeAsStringSync(jsonEncode(config));
      for (final entry in _contracts.entries) {
        final result = await Process.run(
          Platform.resolvedExecutable,
          ['--disable-dart-dev', '--packages=${scratchConfig.path}', executable.path, '--input', entry.key],
          workingDirectory: scratch.path,
          environment: {'DART_SUPPRESS_ANALYTICS': 'true', 'CI': 'true'},
        );
        if (result.exitCode != 0) {
          fail('pigeon-generation-failed', entry.key);
          continue;
        }
        for (final path in entry.value) {
          final generated = File.fromUri(scratch.uri.resolve(path));
          if (!generated.existsSync() || generated.lengthSync() == 0) {
            fail('pigeon-generated-output-missing', path);
            continue;
          }
          final expected = file(path).readAsBytesSync();
          // 与正式 WebHost 生成入口共用确定性后处理，工作区产物仍严格按字节比较。
          final actual = entry.key == 'pigeons/web_host.dart'
              ? utf8.encode(normalizePigeonOutput(generated.readAsStringSync()))
              : generated.readAsBytesSync();
          if (expected.length != actual.length ||
              Iterable<int>.generate(expected.length).any((i) => expected[i] != actual[i])) {
            fail('pigeon-byte-drift', path);
          }
        }
      }
    } finally {
      scratch.deleteSync(recursive: true);
    }
    if (failures == 0) stdout.writeln('PASS pigeon artifacts=4 version=30.0.4');
  }
}

String? _localTarget(String source, String uri) {
  final parsed = Uri.tryParse(uri);
  if (parsed == null || parsed.hasQuery || parsed.hasFragment) return null;
  final Uri target;
  if (uri.startsWith('package:nyx/')) {
    target = Uri(path: 'lib/${uri.substring('package:nyx/'.length)}');
  } else if (parsed.hasScheme || parsed.hasAuthority || uri.startsWith('/')) {
    return null;
  } else {
    target = Uri(path: source).resolveUri(parsed);
  }
  final path = target.normalizePath().path;
  return path.startsWith('lib/') && path.endsWith('.dart') ? path : null;
}

Iterable<String> _directives(List<_Token> tokens) sync* {
  for (var i = 0; i + 1 < tokens.length; i++) {
    final token = tokens[i];
    if (token.string || !{'import', 'export', 'part'}.contains(token.text)) {
      continue;
    }
    // part 可作为普通变量名；只有紧接 URI 的语法才是依赖指令。
    var firstUri = i + 1;
    if (token.text == 'part' && tokens[firstUri].text == 'of') firstUri++;
    if (firstUri >= tokens.length || !tokens[firstUri].string) continue;
    for (i = firstUri; i < tokens.length; i++) {
      final value = tokens[i];
      if (!value.string && value.text == ';') break;
      if (!value.string) continue;
      if (value.text.contains('\\') || value.text.contains(r'$')) {
        throw const FormatException('unsupported-directive-uri');
      }
      yield value.text;
    }
  }
}

final class _Token {
  const _Token(this.text, {this.string = false});
  final String text;
  final bool string;
}

// 词法盘点排除注释和字符串正文，保留导入/导出/part URI（包含条件分支）。
List<_Token> _tokens(String source) {
  final result = <_Token>[];
  var i = 0;
  bool word(int c) => (c >= 65 && c <= 90) || (c >= 97 && c <= 122) ||
      (c >= 48 && c <= 57) || c == 95 || c == 36;
  while (i < source.length) {
    if (source.startsWith('//', i)) {
      final end = source.indexOf('\n', i + 2);
      i = end < 0 ? source.length : end + 1;
    } else if (source.startsWith('/*', i)) {
      i += 2;
      var depth = 1;
      while (i < source.length && depth > 0) {
        if (source.startsWith('/*', i)) { depth++; i += 2; }
        else if (source.startsWith('*/', i)) { depth--; i += 2; }
        else { i++; }
      }
      if (depth != 0) throw const FormatException('unterminated-comment');
    } else {
      final raw = source[i] == 'r' && i + 1 < source.length &&
          (source[i + 1] == '"' || source[i + 1] == "'");
      final start = raw ? i + 1 : i;
      final quote = source[start];
      if (quote == '"' || quote == "'") {
        final delimiter = source.startsWith(quote * 3, start) ? quote * 3 : quote;
        final end = _quotedEnd(source, start, raw: raw);
        result.add(_Token(
          source.substring(start + delimiter.length, end - delimiter.length),
          string: true,
        ));
        i = end;
      } else if (word(source.codeUnitAt(i))) {
        final begin = i++;
        while (i < source.length && word(source.codeUnitAt(i))) { i++; }
        result.add(_Token(source.substring(begin, i)));
      } else {
        if (source[i].trim().isNotEmpty) result.add(_Token(source[i]));
        i++;
      }
    }
  }
  return result;
}

int _quotedEnd(String source, int start, {required bool raw}) {
  final quote = source[start];
  final delimiter = source.startsWith(quote * 3, start) ? quote * 3 : quote;
  var i = start + delimiter.length;
  while (i < source.length) {
    if (source.startsWith(delimiter, i)) return i + delimiter.length;
    if (!raw && source[i] == '\\') {
      i += 2;
    } else if (!raw && source.startsWith(r'${', i)) {
      i = _interpolationEnd(source, i + 2);
    } else {
      i++;
    }
  }
  throw const FormatException('unterminated-string');
}

int _interpolationEnd(String source, int start) {
  var i = start;
  var depth = 1;
  while (i < source.length) {
    if (source.startsWith('//', i)) {
      final end = source.indexOf('\n', i + 2);
      i = end < 0 ? source.length : end + 1;
    } else if (source.startsWith('/*', i)) {
      i += 2;
      var comments = 1;
      while (i < source.length && comments > 0) {
        if (source.startsWith('/*', i)) { comments++; i += 2; }
        else if (source.startsWith('*/', i)) { comments--; i += 2; }
        else { i++; }
      }
    } else if (source[i] == '"' || source[i] == "'") {
      i = _quotedEnd(source, i, raw: false);
    } else if (source[i] == 'r' && i + 1 < source.length &&
        (source[i + 1] == '"' || source[i + 1] == "'")) {
      i = _quotedEnd(source, i + 1, raw: true);
    } else if (source[i] == '{') {
      depth++;
      i++;
    } else if (source[i] == '}') {
      i++;
      if (--depth == 0) return i;
    } else {
      i++;
    }
  }
  throw const FormatException('unterminated-interpolation');
}
