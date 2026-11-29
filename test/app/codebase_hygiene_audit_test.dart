// 自动审计全仓中文说明、领域依赖、界面导入、第三方资产隔离及硬编码凭据。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _sourceRoots = ['lib', 'scripts', 'android/app/src/main/kotlin', 'test'];
const _assetRoots = ['assets', 'lib', 'test', 'android'];
const _textExtensions = {
  'dart', 'kt', 'kts', 'java', 'js', 'mjs', 'cjs', 'ts', 'tsx', 'jsx',
  'py', 'ps1', 'sh', 'bat', 'cmd', 'html', 'css', 'xml', 'json', 'yaml',
  'yml', 'properties', 'gradle', 'toml', 'env', 'txt',
};

String _path(FileSystemEntity entity) => entity.path.replaceAll('\\', '/');

List<FileSystemEntity> _entries(List<String> roots) {
  final entries = <FileSystemEntity>[];
  for (final root in roots) {
    final directory = Directory(root);
    if (!directory.existsSync()) fail('审计根目录不存在：$root');
    entries.addAll(directory.listSync(recursive: true, followLinks: false));
  }
  return entries..sort((a, b) => _path(a).compareTo(_path(b)));
}

String _extension(String path) => path.split('/').last.split('.').last;

bool _isGenerated(String path, String source) =>
    (path.endsWith('.g.dart') || path.endsWith('.freezed.dart')) &&
    source.startsWith('// GENERATED CODE - DO NOT MODIFY BY HAND');

/// 首行须为含汉字的单行注释；兼容带 UTF-8 BOM 的既有文件。
bool _hasChineseHeader(String source) => RegExp(
  r'^\ufeff?//[^\r\n]*[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]',
).hasMatch(source);

int _lineAt(String source, int offset) =>
    '\n'.allMatches(source.substring(0, offset)).length + 1;

void _expectClean(String rule, List<String> violations) {
  expect(violations, isEmpty, reason: '$rule（${violations.length} 处）：\n'
      '${violations.join('\n')}');
}

// 先识别注释和完整字符串，避免把合成源码中的 import 当成真实指令；
// 一个指令中所有字符串均检查，包含多行及条件 import/export 的备用 URI。
Iterable<({String uri, int line})> _dependencies(String source) sync* {
  final tokens = RegExp(
    r'''//[^\r\n]*|/\*|r?(?:"""[\s\S]*?"""|''' "'''[\\s\\S]*?'''" r'''|"(?:\\[\s\S]|[^"\\])*"|'(?:\\[\s\S]|[^'\\])*')|[A-Za-z_$][\w$]*|[^\s]''',
  );
  var cursor = 0;
  var inDirective = false;
  while (cursor < source.length) {
    final match = tokens.matchAsPrefix(source, cursor);
    if (match == null) {
      cursor++;
      continue;
    }
    cursor = match.end;
    final token = match.group(0)!;
    if (token.startsWith('//')) continue;
    if (token == '/*') {
      var depth = 1;
      while (cursor < source.length && depth > 0) {
        if (source.startsWith('/*', cursor)) {
          depth++;
          cursor += 2;
        } else if (source.startsWith('*/', cursor)) {
          depth--;
          cursor += 2;
        } else {
          cursor++;
        }
      }
      continue;
    }
    if (token == 'import' || token == 'export') {
      inDirective = true;
    } else if (token == ';') {
      inDirective = false;
    } else if (inDirective &&
        (token.startsWith("'") || token.startsWith('"') ||
            token.startsWith("r'") || token.startsWith('r"'))) {
      final raw = token.startsWith('r') ? token.substring(1) : token;
      final quoteLength = raw.startsWith("'''") || raw.startsWith('"""')
          ? 3 : 1;
      yield (
        uri: raw.substring(quoteLength, raw.length - quoteLength),
        line: _lineAt(source, match.start),
      );
    }
  }
}

// 只匹配目录/资产名，不禁止自有 jsr_compat_bridge_script.dart 等兼容实现。
String? _assetViolation(String path) {
  final parts = path.split('/');
  final vendorName = RegExp(
    r'^(?:silly[-_ ]?tavern|js[-_ ]slash[-_ ]runner|jsr|'
    r'shu[-_ ]?juku|nvwa|tavern[-_ ]?helper|酒馆助手|女娲)'
    r'(?:$|[-_ .\d(（])',
    caseSensitive: false,
  );
  for (final directory in parts.take(parts.length - 1)) {
    if (vendorName.hasMatch(directory)) return '疑似第三方完整包目录：$directory';
  }
  final name = parts.last;
  final extension = _extension(path).toLowerCase();
  if (vendorName.hasMatch(name) && {
    'zip', '7z', 'rar', 'tar', 'gz', 'tgz', 'apk', 'js', 'mjs', 'cjs',
    'json', 'html', 'css', 'map',
  }.contains(extension)) {
    return '疑似第三方分发包或原始资产';
  }
  if (parts.any((part) => const {
    '角色卡 及 正则 插件 世界书', 'yetan-learning-archive',
  }.contains(part))) {
    return '外部学习归档目录被拷入仓库';
  }
  if (const {
    '微信图片_20261127173942_137_17.png',
    '微信图片_20261127180237_144_17.png',
    '我承诺，讨厌角色只骂角色，和嘉米的猫没有任何关系.png',
    '点赞.png', 'pjsk_1126.json', '预设-Mur 鹿 鹿 6月7日.json',
    '预设_v1.0_男性向版.json', '预设-MieMie-Hub-1.0.1.json',
    'TSE_Ver2.0.1.json', '酒馆助手脚本-数据库本体（手动更新）.json',
    '正则（三合一版）.json',
  }.contains(name) || RegExp(r'^微信图片_\d+.*\.png$').hasMatch(name)) {
    return '已知外部归档角色卡、预设或脚本文件名';
  }
  return null;
}

final _credentialPatterns = <String, RegExp>{
  'OpenAI/Anthropic': RegExp(r'\bsk-[A-Za-z0-9_-]{16,}'),
  'Google API': RegExp(r'\bAIza[A-Za-z0-9_-]{20,}'),
  'Figma': RegExp(r'\bfigd_[A-Za-z0-9_-]{20,}'),
  'GitHub': RegExp(r'\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})'),
  'AWS access key': RegExp(r'\b(?:AKIA|ASIA)[A-Z0-9]{16}\b'),
  'Stripe': RegExp(r'\b(?:sk|rk)_live_[A-Za-z0-9]{16,}'),
  'Slack': RegExp(r'\bxox[baprs]-[A-Za-z0-9-]{20,}'),
};

bool _isPlaceholder(String token) {
  final suffix = token.replaceFirst(
    RegExp(r'^(?:sk-(?:proj-|ant-api\d+-)?|AIza|figd_|gh[pousr]_|'
        r'github_pat_|AKIA|ASIA|(?:sk|rk)_live_|xox[baprs]-)'),
    '',
  );
  // 必须在凭据本身明确标记；测试路径、变量名或同行注释不构成豁免。
  return RegExp(
    r'^(?:test|testing|synthetic|dummy|example|placeholder|fake|redacted|sample)'
    r'(?:$|[-_])', caseSensitive: false,
  ).hasMatch(suffix) || RegExp(r'^([xX0*])\1+$').hasMatch(suffix);
}

Iterable<({String kind, int line})> _credentials(String source) sync* {
  for (final pattern in _credentialPatterns.entries) {
    for (final match in pattern.value.allMatches(source)) {
      if (!_isPlaceholder(match.group(0)!)) {
        yield (kind: pattern.key, line: _lineAt(source, match.start));
      }
    }
  }
}

void main() {
  late Map<String, String> sources;

  setUpAll(() {
    sources = {
      for (final file in _entries(_sourceRoots).whereType<File>())
        if (_textExtensions.contains(_extension(_path(file))))
          _path(file): file.readAsStringSync(),
    };
  });

  test('all owned Dart and Kotlin files start with a Chinese line comment', () {
    _expectClean('首行中文单行注释', [
      for (final entry in sources.entries)
        if (const {'dart', 'kt'}.contains(_extension(entry.key)) &&
            !_isGenerated(entry.key, entry.value) &&
            !_hasChineseHeader(entry.value))
          '${entry.key}:1 缺少以 // 开头且含汉字的首行说明',
    ]);
  });

  test('all domain sources are independent of Flutter and IO', () {
    _expectClean('领域层纯净', [
      for (final entry in sources.entries)
        if (entry.key.startsWith('lib/') &&
            entry.key.contains('/domain/') && entry.key.endsWith('.dart'))
          for (final dependency in _dependencies(entry.value))
            if (dependency.uri.startsWith('package:flutter/') ||
                dependency.uri.startsWith('package:material_ui/') ||
                dependency.uri == 'dart:io' || dependency.uri == 'dart:ui')
              '${entry.key}:${dependency.line} 领域层依赖 ${dependency.uri}',
    ]);
  });

  test('production UI imports use the material_ui entry point', () {
    _expectClean('UI 导入统一', [
      for (final entry in sources.entries)
        if (entry.key.startsWith('lib/') && entry.key.endsWith('.dart'))
          for (final dependency in _dependencies(entry.value))
            if (dependency.uri == 'package:flutter/material.dart')
              '${entry.key}:${dependency.line} 直接依赖 Flutter Material；'
                  '应使用 package:material_ui/material_ui.dart',
    ]);
  });

  test('repository assets exclude third-party bundles and archived cards', () {
    _expectClean('版权资产隔离', [
      for (final entry in _entries(_assetRoots))
        if (_assetViolation(_path(entry)) case final String reason)
          '${_path(entry)}: $reason',
    ]);
  });

  test('source files contain no recognizable hard-coded credentials', () {
    _expectClean('硬编码凭据（不输出密钥内容）', [
      for (final entry in sources.entries)
        for (final credential in _credentials(entry.value))
          '${entry.key}:${credential.line} 疑似 ${credential.kind} 真实凭据',
    ]);
  });

  group('audit detector regression cases', () {
    test('headers require Chinese on the very first comment line', () {
      expect(_hasChineseHeader('// 中文说明\nvoid main() {}'), isTrue);
      for (final source in ['// English\n// 中文', '\n// 中文', '/* 中文 */']) {
        expect(_hasChineseHeader(source), isFalse);
      }
      expect(_isGenerated('test/example.g.dart', '// English'), isFalse);
    });

    test('directives include multiline conditional imports and exports', () {
      const source = '''
// import 'package:flutter/ignored.dart';
/* outer /* nested */ import 'dart:ignored'; */
const fixture = "import 'package:flutter/fixture.dart';";
import /*说明*/
  'safe.dart' if (dart.library.io) 'dart:io';
export 'package:flutter/material.dart';
''';
      expect(_dependencies(source).map((dependency) => dependency.uri), [
        'safe.dart', 'dart:io', 'package:flutter/material.dart',
      ]);
    });

    test('asset matching catches bundles and cards but allows owned bridges', () {
      for (final path in [
        'assets/SillyTavern/public/index.html', 'test/JS-Slash-Runner/dist/a.js',
        'assets/JSR.zip', 'assets/shujuku-1.2.zip', 'assets/NVWA/main.js',
        'test/fixtures/pjsk_1126.json', 'assets/点赞.png',
      ]) {
        expect(_assetViolation(path), isNotNull, reason: path);
      }
      for (final path in [
        'lib/features/tavern_compatibility/data/services/jsr_compat_bridge_script.dart',
        'test/features/plugins/nyx_sdk_jsr_parity_test.dart',
        'assets/brand/nyx_static_icon.png',
      ]) {
        expect(_assetViolation(path), isNull, reason: path);
      }
    });

    test('credentials are detected even in tests; explicit placeholders pass', () {
      for (final prefix in ['sk-', 'AIza', 'figd_', 'ghp_', 'github_pat_']) {
        final candidate = '$prefix${'A9bC2dE3fG4hJ5kL6mN7pQ8rS9tU0vW1'}';
        expect(_credentials(candidate), isNotEmpty, reason: prefix);
        expect(_credentials('${prefix}synthetic-keep-for-audit-tests'), isEmpty);
        expect(_credentials('$prefix${'x' * 40}'), isEmpty);
      }
      expect(_credentials('sk-... sk-synthetic-keep task-a disk-only'), isEmpty);
    });
  });
}
