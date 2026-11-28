// 验证依赖盘点仅生成有界脱敏诊断，拒绝路径绕过且不加载或执行任何资源。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/compatibility/compatibility_assets.dart';
import 'package:nyx/core/platform/compatibility/compatibility_dependency_inventory.dart';
import 'package:nyx/core/platform/compatibility/compatibility_offline_catalog.dart';

const _origin = compatibilityAssetOrigin;
const _base = '$_origin/assets/page.html';
const _css = '$_origin/assets/styles/site.css';
const _alias = 'https://cdn.example/styles/site.css';

CompatibilityAssets _assets() => CompatibilityAssets(
  files: {
    'styles/site.css': Uint8List.fromList([1, 2, 3]),
    'image.png': Uint8List.fromList([4]),
  },
  aliases: {_alias: 'styles/site.css'},
);

CompatibilityDependencyInventory _html(String html, {String? base = _base}) =>
    CompatibilityDependencyInventory.inspectHtml(
      html,
      assets: _assets(),
      documentUrl: base,
    );

CompatibilityDependencyInventory _script(String script) =>
    CompatibilityDependencyInventory.inspectScript(
      script,
      assets: _assets(),
      documentUrl: _base,
    );

void main() {
  test(
    'uses only real registrations; empty inventory invents no libraries',
    () {
      final report = CompatibilityDependencyInventory.inspectHtml(
        '<link rel="stylesheet" href="$_css">'
        '<script src="https://cdn.example/library.js"></script>',
      );
      expect(report.isComplete, isTrue);
      expect(report.dependencies.map((entry) => entry.status), [
        CompatibilityDependencyStatus.missingOffline,
        CompatibilityDependencyStatus.blockedNetwork,
      ]);
      expect(report.hasUnavailableDependencies, isTrue);
      final empty = CompatibilityDependencyInventory.inspectHtml('<p>text</p>');
      expect(empty.dependencies, isEmpty);
      expect(empty.isComplete, isTrue);
    },
  );

  test('reports actual built-in stylesheet without adding library support', () {
    final report = CompatibilityDependencyInventory.inspectHtml(
      '<link rel=stylesheet href="$_origin/assets/nyx/document-v1.css">',
      assets: compatibilityOfflineAssets(),
    );
    expect(
      report.dependencies.single.status,
      CompatibilityDependencyStatus.registeredOffline,
    );
    expect(report.hasUnavailableDependencies, isFalse);
  });

  test(
    'resolves strict canonical, relative, root and exact alias references',
    () {
      final report = _html('''
<LINK REL="alternate STYLESHEET" HREF="$_css">
<link rel=stylesheet href=styles/site.css>
<link rel=stylesheet href='./styles/site.css'>
<link rel=stylesheet href=/assets/styles/site.css>
<link rel=stylesheet href="$_alias">
''');
      expect(report.isComplete, isTrue);
      expect(report.dependencies, hasLength(5));
      expect(
        report.dependencies.every(
          (entry) =>
              entry.status == CompatibilityDependencyStatus.registeredOffline,
        ),
        isTrue,
      );
      expect(report.dependencies.map((entry) => entry.kind).toSet(), {
        CompatibilityDependencyKind.stylesheet,
      });
    },
  );

  test(
    'relative references require the caller actual base, never a guessed one',
    () {
      final withoutBase = _html(
        '<link rel=stylesheet href="styles/site.css">',
        base: null,
      );
      expect(
        withoutBase.dependencies.single.reason,
        CompatibilityDependencyReason.relativeBaseRequired,
      );
      final remote = _html(
        '<link rel=stylesheet href="styles/site.css">',
        base: 'https://other.example/page.html',
      );
      expect(
        remote.dependencies.single.status,
        CompatibilityDependencyStatus.blockedNetwork,
      );
      final exactAlias = _html(
        '<link rel=stylesheet href="site.css">',
        base: 'https://cdn.example/styles/page.html',
      );
      expect(
        exactAlias.dependencies.single.status,
        CompatibilityDependencyStatus.registeredOffline,
      );
      final nested = _html(
        '<link rel=stylesheet href="styles/site.css">',
        base: '$_origin/assets/sub/page.html',
      );
      expect(
        nested.dependencies.single.status,
        CompatibilityDependencyStatus.missingOffline,
      );
    },
  );

  test(
    'URL normalization cannot turn traversal or query aliases into matches',
    () {
      for (final reference in [
        '../styles/site.css',
        '././styles/site.css',
        './/assets/styles/site.css',
        'sub/../styles/site.css',
        '/assets/../assets/styles/site.css',
        'styles//site.css',
        '//cdn.example/styles/site.css',
        r'styles\site.css',
        'styles/%73ite.css',
        'styles/%252e%252e/site.css',
        'styles/site.css?token=secret',
        'styles/site.css#secret',
        ' styles/site.css',
        'styles/site.css ',
        'styles/site.css\n',
        'styles/site&#46;css',
        '$_origin/assets/sub/../styles/site.css',
        '$_origin/assets/%2e/styles/site.css',
        '$_alias?token=secret',
        '$_alias#secret',
        'https://cdn.example:443/styles/site.css',
        'https://user:secret@cdn.example/styles/site.css',
        'https://CDN.EXAMPLE/styles/site.css',
        'HTTPS://cdn.example/styles/site.css',
        'https://cdn.example/styles//site.css',
      ]) {
        final report = _html('<link rel=stylesheet href="$reference">');
        expect(
          report.dependencies.single.status,
          CompatibilityDependencyStatus.rejectedReference,
          reason: reference,
        );
      }
    },
  );

  test('unsupported schemes never become usable offline references', () {
    for (final reference in [
      'file:///data/private.css',
      'data:text/css,body{}',
      'javascript:run()',
      'blob:https://cdn.example/id',
      'content://private/resource',
    ]) {
      final report = _html('<link rel=stylesheet href="$reference">');
      expect(
        report.dependencies.single.reason,
        CompatibilityDependencyReason.unsupportedScheme,
      );
    }
  });

  test(
    'registered bytes are not sufficient for script or wrong MIME support',
    () {
      final report = _html('''
<script src="$_css"></script>
<link rel=stylesheet href="$_origin/assets/image.png">
<script type=module>import "$_css";</script>
''');
      expect(report.dependencies, hasLength(3));
      expect(
        report.dependencies.every(
          (entry) =>
              entry.reason ==
              CompatibilityDependencyReason.unsupportedResourceType,
        ),
        isTrue,
      );
      expect(report.hasUnavailableDependencies, isTrue);
    },
  );

  test('does not inspect HTML comments, attribute text, raw text or script strings', () {
    final report = _html('''
<!-- <script src="https://hidden.example/one.js"></script> -->
<div title='<link rel="stylesheet" href="https://hidden.example/two.css">'>ok</div>
<textarea><script src="https://hidden.example/three.js"></script></textarea>
<style>/* <script src="https://hidden.example/four.js"></script> */</style>
<script>
// import "https://hidden.example/five.js";
/* import "https://hidden.example/six.js"; */
const text = 'import "https://hidden.example/seven.js"';
object.import('https://hidden.example/eight.js');
</script>
<link rel=stylesheet href="$_css">
''');
    expect(report.isComplete, isTrue);
    expect(report.dependencies, hasLength(1));
    expect(
      report.dependencies.single.status,
      CompatibilityDependencyStatus.registeredOffline,
    );
  });

  test(
    'HTML entities and ambiguous comments cannot hide dependencies silently',
    () {
      for (final source in [
        '<link rel="style&#115;heet" href="$_css">',
        '<!-- comment --!><script src="remote.js"></script><!-- later -->',
        '<!--><script src="remote.js"></script><!-- later -->',
        '<!-- nested <!-- -->',
      ]) {
        expect(_html(source).isComplete, isFalse);
      }
    },
  );

  test(
    'enumerates supported import and re-export syntax with original offsets',
    () {
      const script = '''
import './one.js';
import one from './two.js';
import {two, three as alias,} from './three.js';
import * as space from './four.js';
import five, {six} from './five.js';
import seven, * as other from './six.js';
export * from './seven.js';
export * as eight from './eight.js';
export {nine as ten} from './nine.js';
const later = import(/* comment */ './ten.js');
export {one};
export const value = 3;
const meta = import.meta.url;
''';
      final report = _script(script);
      expect(report.isComplete, isTrue);
      expect(report.dependencies, hasLength(10));
      expect(
        report.dependencies.every(
          (entry) =>
              entry.status == CompatibilityDependencyStatus.missingOffline,
        ),
        isTrue,
      );
      for (final entry in report.dependencies) {
        expect(script[entry.offset], "'");
      }
      final html = '<p>你好</p><script type=module>$script</script>';
      final fromHtml = _html(html);
      expect(fromHtml.dependencies.first.offset, html.indexOf("'./one.js'"));
    },
  );

  test(
    'bare module specifiers never imply a supported package or asset path',
    () {
      for (final value in [
        'unknown-package',
        '@scope/package',
        'styles/site.css',
      ]) {
        final report = _script("import '$value';");
        expect(
          report.dependencies.single.reason,
          CompatibilityDependencyReason.bareModuleSpecifier,
        );
      }
    },
  );

  test('dynamic nonliteral imports and import attributes are explicitly incomplete', () {
    for (final source in [
      'import(name)',
      "import('./a.js' + name)",
      "import('./a.js', {with: {type: 'json'}})",
      "import data from './a.json' with {type: 'json'};",
      "import './a.json' assert {type: 'json'};",
      "import thing, from './a.js';",
      "import './a.js' + name;",
      "import './a.js'\nimport './b.js' + name;",
      "import {foo from './a.js';",
    ]) {
      final report = _script(source);
      expect(report.isComplete, isFalse, reason: source);
      expect(report.dependencies, isEmpty, reason: source);
      expect(
        report.diagnostics.first.code,
        CompatibilityDependencyDiagnosticCode.unsupportedImportSyntax,
      );
    }
  });

  test(
    'templates, regex, escapes and unterminated strings stop lexical guessing',
    () {
      for (final source in [
        r'const text = `import "hidden.js"; ${import("real.js")}`;',
        r'const pattern = /import("hidden.js")/;',
        r'import\u0028("real.js")',
        'const string = "unterminated',
        '/* import "hidden.js";',
        '<!-- import "hidden.js";',
        'const value = 6 / 2; import "real.js";',
        'const object = {import(value) { return "hidden.js"; }};',
      ]) {
        final report = _script(source);
        expect(report.isComplete, isFalse, reason: source);
        expect(report.dependencies, isEmpty, reason: source);
      }
      final escaped = _script(r"import './styles/\u0073ite.css';");
      expect(
        escaped.dependencies.single.status,
        CompatibilityDependencyStatus.rejectedReference,
      );
    },
  );

  test('a dot inside a preceding string is not member access', () {
    final report = _script('"."\nimport "./real.js";');
    expect(report.isComplete, isTrue);
    expect(report.dependencies, hasLength(1));
  });

  test('script comments end at every JS line separator', () {
    for (final separator in ['\r', '\n', '\u2028', '\u2029']) {
      final report = _script(
        '// hidden import "fake.js";$separator'
        'import "./real.js";',
      );
      expect(report.dependencies, hasLength(1));
      expect(report.isComplete, isTrue);
    }
  });

  test(
    'base, import maps, foreign contexts and malformed HTML are incomplete',
    () {
      for (final source in [
        '<base href="$_origin/assets/">',
        '<script type=importmap>{"imports":{"x":"secret"}}</script>',
        '<script type="unknown">import "./secret.js";</script>',
        '<template><script src="./secret.js"></script></template>',
        '<svg><script href="./secret.js"></script></svg>',
        '<noscript><link rel=stylesheet href="$_css"></noscript>',
        '<script src="first.js" SRC="second.js"></script>',
        '<script src="unclosed.js>',
        '<!-- unclosed',
        '<script>import "./secret.js";',
        '<textarea>text</textarea data-x><script src="real.js"></script></textarea>',
        '<style>text</style/><script src="real.js"></script></style>',
        '<?xml something?>',
      ]) {
        expect(_html(source).isComplete, isFalse, reason: source);
      }
    },
  );

  test(
    'script src body is inert and importmap contents are never specifiers',
    () {
      final report = _html('''
<script src="https://cdn.example/external.js">import "fake.js";</script>
<script type=importmap>{"imports":{"x":"https://secret.example/x.js"}}</script>
''');
      expect(report.dependencies, hasLength(1));
      expect(
        report.dependencies.single.kind,
        CompatibilityDependencyKind.scriptSource,
      );
      expect(
        report.diagnostics.single.code,
        CompatibilityDependencyDiagnosticCode.unsupportedImportMap,
      );
    },
  );

  test(
    'invalid document base produces fixed diagnostics and no fallback guess',
    () {
      final report = _html(
        '<link rel=stylesheet href="styles/site.css">',
        base: 'https://user:secret@example.test/base?key=secret',
      );
      expect(report.isComplete, isFalse);
      expect(
        report.diagnostics.single.code,
        CompatibilityDependencyDiagnosticCode.invalidDocumentUrl,
      );
      expect(
        report.dependencies.single.reason,
        CompatibilityDependencyReason.relativeBaseRequired,
      );
      expect(report.toString(), isNot(contains('secret')));
    },
  );

  test(
    'all output is detached, immutable and free of raw URLs and credentials',
    () {
      final report = _html('''
<link rel=stylesheet href="https://user:credential-marker@host.example/private-marker.css?token=query-marker">
<script>import 'https://host.example/path-marker.js';</script>
<script>import(nameWithPrivateMarker)</script>
''');
      final encoded = jsonEncode(report.toJson());
      final descriptions =
          '$report ${report.dependencies} ${report.diagnostics}';
      for (final marker in [
        'credential-marker',
        'private-marker',
        'query-marker',
        'path-marker',
        'host.example',
        'nameWithPrivateMarker',
        'https://',
      ]) {
        expect(encoded, isNot(contains(marker)));
        expect(descriptions, isNot(contains(marker)));
      }
      expect(() => report.dependencies.clear(), throwsUnsupportedError);
      expect(() => report.diagnostics.clear(), throwsUnsupportedError);
      (report.toJson()['dependencies'] as List).clear();
      expect(report.dependencies, hasLength(2));
    },
  );

  test('source limits reject the entire input, including UTF-8 expansion', () {
    for (final source in [
      'x' * (compatibilityDependencyMaxSourceBytes + 1),
      '界' * (compatibilityDependencyMaxSourceBytes ~/ 3 + 1),
    ]) {
      final report = _html(source);
      expect(report.dependencies, isEmpty);
      expect(
        report.diagnostics.single.code,
        CompatibilityDependencyDiagnosticCode.sourceLimit,
      );
    }
    expect(
      _html('x' * compatibilityDependencyMaxSourceBytes).isComplete,
      isTrue,
    );
  });

  test('entry, diagnostic, tag, token and specifier budgets are bounded', () {
    final entries = _html(
      '<link rel=stylesheet href="$_css">' *
          (compatibilityDependencyMaxEntries + 1),
    );
    expect(entries.dependencies, hasLength(compatibilityDependencyMaxEntries));
    expect(
      entries.diagnostics.last.code,
      CompatibilityDependencyDiagnosticCode.entryLimit,
    );
    final diagnostics = _html(
      '<script type=unknown></script>' *
          (compatibilityDependencyMaxDiagnostics + 1),
    );
    expect(
      diagnostics.diagnostics,
      hasLength(compatibilityDependencyMaxDiagnostics),
    );
    expect(
      diagnostics.diagnostics.last.code,
      CompatibilityDependencyDiagnosticCode.diagnosticLimit,
    );
    final tag = _html(
      '<link title="${'x' * compatibilityDependencyMaxTagLength}">',
    );
    expect(
      tag.diagnostics.single.code,
      CompatibilityDependencyDiagnosticCode.tagLimit,
    );
    final tokens = _script(';' * (compatibilityDependencyMaxTokens + 1));
    expect(
      tokens.diagnostics.single.code,
      CompatibilityDependencyDiagnosticCode.tokenLimit,
    );
    final specifier = _script(
      "import '${'x' * (compatibilityDependencyMaxSpecifierLength + 1)}';",
    );
    expect(
      specifier.dependencies.single.status,
      CompatibilityDependencyStatus.rejectedReference,
    );
  });

  test('inspection is synchronous and performs no HTTP, scheduling or asset mutation', () {
    final assets = _assets();
    final bytesBefore = assets.files.map(
      (key, value) => MapEntry(key, List<int>.from(value)),
    );
    final aliasesBefore = Map<String, String>.from(assets.aliases);
    CompatibilityDependencyInventory? first;
    CompatibilityDependencyInventory? second;
    HttpOverrides.runZoned(
      () {
        runZoned(
          () {
            const source =
                '''
<script src="https://unreachable.example/code.js"></script>
<script>fetch('https://unreachable.example'); globalThis.changed = true;</script>
<link rel=stylesheet href="$_css">
''';
            first = CompatibilityDependencyInventory.inspectHtml(
              source,
              assets: assets,
            );
            second = CompatibilityDependencyInventory.inspectHtml(
              source,
              assets: assets,
            );
          },
          zoneSpecification: ZoneSpecification(
            scheduleMicrotask: (_, _, _, _) =>
                fail('must not schedule microtasks'),
            createTimer: (_, _, _, _, _) =>
                throw StateError('must not create timers'),
            createPeriodicTimer: (_, _, _, _, _) =>
                throw StateError('must not create periodic timers'),
            print: (_, _, _, _) => fail('must not log input'),
          ),
        );
      },
      createHttpClient: (_) => throw StateError('must not create HTTP clients'),
    );
    expect(first!.toJson(), second!.toJson());
    expect(first!.dependencies, hasLength(2));
    expect(assets.files, bytesBefore);
    expect(assets.aliases, aliasesBefore);
  });
}
