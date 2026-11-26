// 用自造清单与源码验证 ST 诊断分类、摘要边界及恶意 ZIP 拒绝，不运行脚本。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/data/services/plugin_archive_validator.dart';
import 'package:nyx/features/plugins/data/services/plugin_manifest_codec.dart';
import 'package:nyx/features/plugins/data/services/static_st_extension_diagnostics.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/models/st_extension_diagnosis.dart';
import 'package:nyx/features/plugins/domain/services/st_extension_diagnostics.dart';

import '../../plugin_package_fixture.dart';

Map<String, Object?> _manifest() => {
  'display_name': '合成诊断样本',
  'js': 'dist/index.js',
  'requires': <String>[],
  'optional': <String>[],
};

Uint8List _zip({
  Map<String, Object?>? manifest,
  String source = 'const localOnly = 1;',
  List<ZipTestEntry> extra = const [],
}) => testZip([
  ZipTestEntry('manifest.json', utf8.encode(jsonEncode(manifest ?? _manifest()))),
  ZipTestEntry('dist/index.js', utf8.encode(source), method: 8),
  ...extra,
]);

Matcher _failure(String code) => throwsA(
  isA<PluginPackageException>().having((error) => error.code, 'code', code),
);

void main() {
  const StExtensionDiagnostics diagnostics = StaticStExtensionDiagnostics();
  group('ST compatibility summary', () {
    test('页面型保留 DOM/jQuery/网络/Node 线索，永不成为可安装插件', () {
      final result = diagnostics.diagnose(_zip(source: r'''
        const node = document.querySelector('#chat');
        $('#extensions_settings').append(node);
        fetch('/api/plugins/example');
      '''));
      expect(result.kind, StExtensionKind.page);
      expect(result.capabilities, containsAll({
        StExtensionCapability.dom,
        StExtensionCapability.jquery,
        StExtensionCapability.network,
        StExtensionCapability.nodeEndpoint,
      }));
      expect(result.blockers, containsAll({
        StExtensionBlocker.unsupportedStHost,
        StExtensionBlocker.pageHostRequired,
        StExtensionBlocker.networkUnavailable,
        StExtensionBlocker.nodeBackendRequired,
      }));
      expect(result.canRunDirectly, isFalse);
      expect(result.canInstallAsNyxPlugin, isFalse);
      expect(result.isExhaustive, isFalse);
    });
    test('分别报告必需模块、可选模块、扩展依赖和 ST 最低版本', () {
      final result = diagnostics.diagnose(_zip(manifest: {
        ..._manifest(),
        'requires': ['vectors'],
        'optional': ['tts'],
        'dependencies': ['third-party/helper'],
        'minimum_client_version': '1.13.0',
        'hooks': {'activate': 'init'},
        'generate_interceptor': 'intercept',
        'loading_order': 300,
        'future_field': {'notCopied': true},
      }));
      final manifest = result.manifest;
      expect(manifest.requiredModules, ['vectors']);
      expect(manifest.optionalModules, ['tts']);
      expect(manifest.extensionDependencies, ['third-party/helper']);
      expect(manifest.minimumClientVersion, '1.13.0');
      expect(manifest.hasHooks, isTrue);
      expect(manifest.hasGenerationInterceptor, isTrue);
      expect(manifest.unknownFieldCount, 1);
      expect(result.kind, StExtensionKind.service);
      expect(result.blockers, containsAll({
        StExtensionBlocker.dependenciesUnresolved,
        StExtensionBlocker.clientVersionUnverified,
      }));
      expect(result.capabilities, contains(StExtensionCapability.generation));
    });
    test('只声明可选模块不产生必需依赖阻断，未声明版本返回 null', () {
      final result = diagnostics.diagnose(_zip(manifest: {
        ..._manifest(), 'optional': ['tts'],
      }));
      expect(result.manifest.minimumClientVersion, isNull);
      expect(result.blockers, {StExtensionBlocker.unsupportedStHost});
    });
    test('空的可选脚本/样式与 null 最低版本按未声明处理', () {
      final result = diagnostics.diagnose(_zip(manifest: {
        ..._manifest(),
        'js': '',
        'css': '',
        'minimum_client_version': null,
      }));
      expect(result.manifest.hasScript, isFalse);
      expect(result.manifest.hasStyle, isFalse);
      expect(result.manifest.minimumClientVersion, isNull);
      // 包中已有源码仍须扫描，不因入口为空而跳过。
      expect(result.scannedFileCount, 1);
    });
    test('服务型报告 context、事件、生成、提示、slash 与网络能力', () {
      final result = diagnostics.diagnose(_zip(source: '''
        const context = SillyTavern.getContext();
        context.eventSource.on(eventTypes.READY, () => generateQuietPrompt());
        setExtensionPrompt(); SlashCommandParser.addCommandObject();
        fetch('https://example.invalid/api');
      '''));
      expect(result.kind, StExtensionKind.service);
      expect(result.capabilities, containsAll({
        StExtensionCapability.stContext,
        StExtensionCapability.events,
        StExtensionCapability.generation,
        StExtensionCapability.promptInjection,
        StExtensionCapability.slashCommands,
        StExtensionCapability.network,
      }));
      expect(result.capabilities, isNot(contains(StExtensionCapability.dom)));
    });
    test('数据型设置与世界书可同时依赖 context，未知脚本不会宣称数据兼容', () {
      final result = diagnostics.diagnose(_zip(source: '''
        const settings = getContext().extensionSettings;
        loadWorldInfo(); saveSettingsDebounced();
      '''));
      expect(result.kind, StExtensionKind.data);
      expect(result.capabilities, containsAll({
        StExtensionCapability.settings,
        StExtensionCapability.worldInfo,
        StExtensionCapability.stContext,
      }));
      expect(diagnostics.diagnose(_zip()).kind, StExtensionKind.unknown);
      final dataZip = testZip([
        ZipTestEntry('manifest.json', utf8.encode(jsonEncode({
          'display_name': '纯数据',
        }))),
        ZipTestEntry('data.json', utf8.encode('{"sample":1}')),
      ]);
      expect(diagnostics.diagnose(dataZip).kind, StExtensionKind.data);
    });
    test('扫描未被入口引用的源码与本地页面，不跟随 CDN', () {
      final bytes = _zip(extra: [
        ZipTestEntry('lib/network.cjs', utf8.encode('new WebSocket();')),
        ZipTestEntry('view.html', utf8.encode(
          '<script src="https://example.invalid/cdn.js"></script>',
        )),
        ZipTestEntry('theme.css', utf8.encode('#chat { color: red; }')),
        ZipTestEntry('assets/image.bin', [0, 255, 127]),
      ]);
      final result = diagnostics.diagnose(bytes);
      expect(result.kind, StExtensionKind.page);
      expect(result.capabilities, contains(StExtensionCapability.network));
      expect(result.fileCount, 6);
      expect(result.scannedFileCount, 4);
      expect(result.scannedBytes, greaterThan(0));
      expect(result.uncompressedBytes, greaterThan(result.scannedBytes));
    });
    test('摘要集合不可变，toString 不泄露名称、依赖、URL 或源码', () {
      final result = diagnostics.diagnose(_zip(manifest: {
        ..._manifest(), 'display_name': 'sensitive-name',
        'requires': ['sensitive-module'],
      }, source: 'fetch("https://example.invalid/private?key=secret");'));
      expect(() => result.capabilities.clear(), throwsUnsupportedError);
      expect(() => result.blockers.clear(), throwsUnsupportedError);
      expect(() => result.manifest.requiredModules.clear(), throwsUnsupportedError);
      expect(() => result.manifest.optionalModules.add('x'), throwsUnsupportedError);
      expect(() => result.manifest.extensionDependencies.add('x'), throwsUnsupportedError);
      expect(result.toString(), 'StExtensionDiagnosis(<redacted>)');
      expect(result.manifest.toString(), 'StExtensionManifestSummary(<redacted>)');
    });
    test('无限循环、异常与动态代码只被静态读取且返回阻断原因', () {
      final result = diagnostics.diagnose(_zip(source: '''
        throw new Error('never execute');
        while (true) {}
        eval('fetch("https://example.invalid/leak")');
        new Function('return process.exit()')();
      '''));
      expect(result.capabilities, contains(StExtensionCapability.dynamicCode));
      expect(result.blockers, contains(StExtensionBlocker.dynamicCodeNotInspected));
      expect(result.canRunDirectly, isFalse);
    });
    test('ST 与 Nyx 的清单通道保持隔离，原有 Nyx 编解码契约不变', () {
      expect(() => const PluginArchiveValidator().validate(_zip()), _failure('manifest'));
      expect(() => diagnostics.diagnose(pluginZip()), _failure('manifest'));
      final original = PluginManifestCodec.decode(utf8.encode(jsonEncode(pluginManifest())));
      final decoded = PluginManifestCodec.decode(utf8.encode(jsonEncode(
        PluginManifestCodec.encode(original),
      )));
      expect(decoded.id, original.id);
      expect(decoded.schemaVersion, 1);
      expect(decoded.abiVersion, 1);
    });
  });

  group('bounded external manifest', () {
    test('拒绝字段类型、数量、长度、重复依赖、非法版本与钩子', () {
      for (final changes in <Map<String, Object?>>[
        {'display_name': ''}, {'display_name': 'x' * 121},
        {'display_name': 'bad\nname'},
        {'requires': 'vectors'}, {'optional': null},
        {'dependencies': ['a', 'a']}, {'requires': [1]},
        {'requires': List.generate(65, (i) => 'module$i')},
        {'requires': ['a' * 129]}, {'requires': ['../unsafe']},
        {'dependencies': ['https://example.invalid/dependency']},
        {'minimum_client_version': 'latest'},
        {'hooks': {'activate': 'run()'}}, {'hooks': []},
        {'generate_interceptor': 'evil()'},
        {'i18n': []}, {'i18n': {'en': 1}},
      ]) {
        expect(() => diagnostics.diagnose(_zip(manifest: {
          ..._manifest(), ...changes,
        })), _failure('manifest'));
      }
    });
    test('拒绝损坏 JSON、重复键、嵌套超深和清单超限', () {
      for (final text in [
        '{broken', '[]',
        '{"display_name":"one","display_name":"two"}',
        '{"display_name":"one","unknown":{"x":1,"x":2}}',
        '{"display_name":"one","unknown":${'[' * 40}0${']' * 40}}',
      ]) {
        expect(() => diagnostics.diagnose(testZip([
          ZipTestEntry('manifest.json', utf8.encode(text)),
        ])), _failure('manifest'));
      }
      expect(() => diagnostics.diagnose(testZip([
        ZipTestEntry('manifest.json', List.filled(64 * 1024 + 1, 32)),
      ])), _failure('size'));
      expect(() => diagnostics.diagnose(testZip([
        ZipTestEntry('manifest.json', [255]),
      ])), _failure('manifest'));
    });
    test('拒绝缺失清单、丢失文件、不安全路径及无效源码编码', () {
      expect(() => diagnostics.diagnose(testZip([
        ZipTestEntry('file.js', [1]),
      ])), _failure('manifest'));
      expect(() => diagnostics.diagnose(_zip(manifest: {
        ..._manifest(), 'js': 'missing.js',
      })), _failure('entry'));
      expect(() => diagnostics.diagnose(_zip(manifest: {
        ..._manifest(), 'js': '../escape.js',
      })), _failure('path'));
      expect(() => diagnostics.diagnose(_zip(manifest: {
        ..._manifest(), 'css': 'https://example.invalid/style.css',
      })), _failure('path'));
      expect(() => diagnostics.diagnose(_zip(extra: [
        ZipTestEntry('invalid.js', [255]),
      ])), _failure('contents'));
      final result = diagnostics.diagnose(_zip(manifest: {
        ..._manifest(), 'i18n': {'en': 'i18n/en.json'},
      }, extra: [
        ZipTestEntry('i18n/en.json', utf8.encode('{}')),
      ]));
      expect(result.manifest.hasScript, isTrue);
    });
  });

  group('shared ZIP safety', () {
    test('诊断也拒绝 zip-slip、链接、重复、大小写冲突及重叠路径', () {
      for (final entries in [
        [ZipTestEntry('../outside.js', [1])],
        [ZipTestEntry(r'lib\outside.js', [1])],
        [ZipTestEntry('/outside.js', [1])],
        [ZipTestEntry('C:/outside.js', [1])],
        [ZipTestEntry('link.js', [1], mode: 0xa000)],
        [ZipTestEntry('dist/index.js', [1])],
        [ZipTestEntry('DIST/INDEX.JS', [1])],
        [ZipTestEntry('dist', [1])],
      ]) {
        expect(() => diagnostics.diagnose(_zip(extra: entries)),
          throwsA(isA<PluginPackageException>()));
      }
    });
    test('沿用压缩包、文件、总字节、JS/CSS、文件数限制并限制 HTML 扫描', () {
      final bytes = _zip();
      for (final limits in [
        PluginPackageLimits(archiveBytes: bytes.length - 1),
        const PluginPackageLimits(fileBytes: 1),
        const PluginPackageLimits(totalBytes: 1),
        const PluginPackageLimits(jsBytes: 1),
        const PluginPackageLimits(fileCount: 1),
      ]) {
        expect(() => StaticStExtensionDiagnostics(limits: limits).diagnose(bytes),
          _failure('size'));
      }
      expect(() => const StaticStExtensionDiagnostics(
        limits: PluginPackageLimits(cssBytes: 1),
      ).diagnose(_zip(extra: [
        ZipTestEntry('style.css', utf8.encode('body {}')),
      ])), _failure('size'));
      expect(() => const StaticStExtensionDiagnostics(
        limits: PluginPackageLimits(jsBytes: 64),
      ).diagnose(_zip(extra: [
        ZipTestEntry('one.html', List.filled(40, 32)),
        ZipTestEntry('two.htm', List.filled(40, 32)),
      ])), _failure('size'));
      expect(() => const StaticStExtensionDiagnostics(
        limits: PluginPackageLimits(jsBytes: 32),
      ).diagnose(_zip(extra: [
        ZipTestEntry('extra.cjs', List.filled(32, 32)),
      ])), _failure('size'));
    });
    test('恶意解压炸弹、CRC 损坏、截断和加密不会交给扫描器', () {
      expect(() => diagnostics.diagnose(_zip(extra: [
        ZipTestEntry('bomb.js', List.filled(100000, 65), method: 8, declaredSize: 1),
      ])), _failure('size'));
      final badCrc = _zip();
      badCrc[30 + 'manifest.json'.length] ^= 1;
      expect(() => diagnostics.diagnose(badCrc), _failure('integrity'));
      final bytes = _zip();
      expect(() => diagnostics.diagnose(bytes.sublist(0, bytes.length - 1)),
        _failure('archive'));
      expect(() => diagnostics.diagnose(_zip(extra: [
        ZipTestEntry('encrypted.js', [1], flags: 1),
      ])), _failure('archive'));
    });
    test('对外失败信息不包含恶意路径和底层异常', () {
      const secret = '../private-token.js';
      try {
        diagnostics.diagnose(_zip(extra: [ZipTestEntry(secret, [1])]));
        fail('应拒绝路径');
      } on PluginPackageException catch (error) {
        expect(error.toString(), isNot(contains('private-token')));
        expect(error.toString(), isNot(contains('FormatException')));
      }
    });
  });
}
