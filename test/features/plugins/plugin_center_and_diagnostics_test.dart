// 用合成插件包验证静态依赖、升级保留、声明式设置及工坊与会话隔离。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/di/app_plugin_composition.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';
import 'package:nyx/features/plugins/data/repositories/builtin_plugin_preferences.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_package_repository.dart';
import 'package:nyx/features/plugins/data/services/plugin_archive_validator.dart';
import 'package:nyx/features/plugins/data/services/plugin_backup_participant.dart';
import 'package:nyx/features/plugins/data/services/plugin_package_storage.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/presentation/pages/plugins_page.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_install_preview_dialog.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_settings_view.dart';
import 'package:nyx/features/stories/presentation/pages/chat_plugins_page.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../../support/memory_plugin_package_repository.dart';
import 'plugin_package_fixture.dart';

void main() {
  test('原生 ZIP 校验拒绝目录穿越和超限解压包', () {
    expect(
      () => const PluginArchiveValidator().validate(
        pluginZip(
          extra: [
            ZipTestEntry('../escape.mjs', [0]),
          ],
        ),
      ),
      _packageError('path'),
    );
    expect(
      () => const PluginArchiveValidator(
        limits: PluginPackageLimits(fileBytes: 1024),
      ).validate(pluginZip(source: 'x' * 1025)),
      _packageError('size'),
    );
  });

  test('升级容量失败保留当前版，成功只发布新摘要并保留上一版供恢复', () async {
    final root = await Directory.systemTemp.createTemp('nyx-plugin-upgrade-');
    addTearDown(() => root.delete(recursive: true));
    LocalPluginPackageRepository open({int maxBytes = 1000000}) =>
        LocalPluginPackageRepository(
          storage: PluginPackageStorage(
            privateDirectory: () async => root,
            maxBytes: maxBytes,
          ),
        );
    final repository = open();
    final firstBytes = pluginZip(source: 'original');
    final first = await repository.preview(firstBytes);
    await repository.confirm(first, grants: first.manifest.capabilities);
    final secondBytes = pluginZip(
      manifest: pluginManifest(
        version: '2.0.0',
        capabilities: ['storage.local', 'ui.render'],
      ),
      source: 'updated',
    );
    final limited = open(maxBytes: 1);
    final rejected = await limited.preview(secondBytes);
    await expectLater(
      limited.confirmUpgrade(rejected, grants: rejected.manifest.capabilities),
      _packageError('capacity'),
    );
    expect((await open().listInstalled()).single.digest, first.digest);
    expect(
      utf8.decode(
        await open().readFile(first.manifest.id, first.digest, 'main.mjs'),
      ),
      'original',
    );

    final second = await repository.preview(secondBytes);
    expect(second.previousDigest, first.digest);
    await repository.confirmUpgrade(
      second,
      grants: second.manifest.capabilities,
    );
    expect((await open().listInstalled()).single.digest, second.digest);
    await expectLater(
      open().readFile(first.manifest.id, first.digest, 'main.mjs'),
      _packageError('conflict'),
    );
    final stage = await Directory('${root.path}/stage').create();
    final backup = PluginBackupParticipant(root, root);
    final changes = await backup.collect(stage);
    expect(changes.skippedEntries, 0);
    expect(
      changes.files.map((file) => file.relativePath),
      containsAll([
        'plugins-v1/${first.manifest.id}/${first.digest}/main.mjs',
        'plugins-v1/${first.manifest.id}/${second.digest}/main.mjs',
      ]),
    );
    await backup.validate(stage);

    final restore = await repository.preview(firstBytes);
    await repository.confirmUpgrade(
      restore,
      grants: restore.manifest.capabilities,
    );
    expect((await open().listInstalled()).single.digest, first.digest);
  });

  testWidgets('升级预览对比版本、展示声明权限并要求确认', (tester) async {
    const validator = PluginArchiveValidator();
    final old = validator.validate(pluginZip());
    final next = validator.validate(
      pluginZip(
        manifest: pluginManifest(
          version: '2.0.0',
          capabilities: ['storage.local', 'ui.render'],
        ),
      ),
    );
    await _pumpApp(
      tester,
      Scaffold(
        body: PluginInstallPreviewDialog(
          supportsUpgrade: true,
          previous: PluginInstallation(
            manifest: old.manifest,
            digest: old.digest,
            installedAt: DateTime.utc(2026),
            grantedCapabilities: old.manifest.capabilities,
          ),
          preview: PluginInstallPreview(
            manifest: next.manifest,
            digest: next.digest,
            fileCount: next.files.length,
            uncompressedBytes: next.uncompressedBytes,
            previousDigest: old.digest,
          ),
        ),
      ),
    );
    expect(find.textContaining('版本 1.0.0 → 2.0.0'), findsOneWidget);
    expect(find.text('所需权限'), findsOneWidget);
    for (final capability in next.manifest.capabilities) {
      expect(find.text(capability.label), findsOneWidget);
    }
    expect(find.widgetWithText(FilledButton, '确认升级'), findsOneWidget);
  });

  testWidgets('设置五种控件均可编辑、校验、保存并恢复默认值', (tester) async {
    final values = <String, Object?>{};
    await _pumpApp(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: PluginSettingsView(
            fields: [
              PluginSettingField(
                key: 'toggle',
                label: '开关',
                type: PluginSettingFieldType.toggle,
                defaultValue: false,
              ),
              PluginSettingField(
                key: 'text',
                label: '名称',
                type: PluginSettingFieldType.text,
                defaultValue: '默认',
              ),
              PluginSettingField(
                key: 'number',
                label: '数量',
                type: PluginSettingFieldType.number,
                min: -2,
                max: 5,
                defaultValue: 0,
              ),
              PluginSettingField(
                key: 'select',
                label: '选择',
                type: PluginSettingFieldType.select,
                options: ['A', 'B'],
                defaultValue: 'A',
              ),
              PluginSettingField(
                key: 'slider',
                label: '比率',
                type: PluginSettingFieldType.slider,
                min: 2,
                max: 8,
                defaultValue: 3,
              ),
            ],
            values: const {'select': 'INVALID', 'slider': 99},
            onChanged: (key, value) async => values[key] = value,
          ),
        ),
      ),
    );
    final number = find.byType(TextField).at(1);
    final dropdown = find.byType(NyxSelectField<String?>);
    final slider = find.byType(Slider);
    expect(tester.widget<NyxSelectField<String?>>(dropdown).value, 'A');
    expect(tester.widget<Slider>(slider).value, 3);
    await tester.tap(find.byType(SwitchListTile));
    await tester.enterText(find.byType(TextField).first, '编辑');
    for (final input in ['-2.1', '5.1', 'NaN']) {
      await tester.enterText(number, input);
      await tester.pump();
      expect(find.text('请输入范围内的数字'), findsOneWidget);
      expect(values.containsKey('number'), isFalse);
    }
    for (final input in ['-2', '5']) {
      await tester.enterText(number, input);
      await tester.pumpAndSettle();
      expect(values['number'], num.parse(input));
    }
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('B').last);
    await tester.pumpAndSettle();
    tester.widget<Slider>(slider).onChanged!(9);
    await tester.pump();
    expect(values.containsKey('slider'), isFalse);
    tester.widget<Slider>(slider).onChanged!(8);
    await tester.pumpAndSettle();
    expect(values, {
      'toggle': true,
      'text': '编辑',
      'number': 5,
      'select': 'B',
      'slider': 8,
    });
    await tester.enterText(number, '999');
    await _tapAction(tester, '恢复默认值');
    expect(values, {
      'toggle': false,
      'text': '默认',
      'number': 0,
      'select': 'A',
      'slider': 3,
    });
    expect(tester.widget<TextField>(number).controller!.text, '0');
    expect(find.text('请输入范围内的数字'), findsNothing);
  });

  testWidgets('同一仓库的工坊显示全局入口，会话只展示包授权', (tester) async {
    final repository = MemoryPluginPackageRepository()
      ..installed.add(samplePluginInstallation());
    final builtinPlugins = BuiltinPluginPreferencesController(
      catalog: AppPluginComposition().catalog,
    );
    addTearDown(builtinPlugins.dispose);
    await _pumpApp(
      tester,
      PluginsPage(repository: repository, builtinPlugins: builtinPlugins),
      routes: {
        '/session': (_) => ChatPluginsPage(
          repository: repository,
          grants: const [],
          canChange: true,
          onChanged: (_) async => true,
        ),
      },
    );
    expect(find.text('Nyx 原生插件'), findsOneWidget);
    expect(find.byKey(const Key('plugins-install-menu')), findsOneWidget);
    await _scrollTo(tester, find.text('卸载'));
    expect(find.text('卸载'), findsOneWidget);

    Navigator.of(tester.element(find.byType(PluginsPage)))
        .pushNamed('/session');
    await tester.pumpAndSettle();
    expect(find.text('本地插件'), findsOneWidget);
    expect(find.text('会话插件'), findsOneWidget);
    for (final label in ['插件中心', '安装', '卸载']) {
      expect(find.text(label), findsNothing);
    }
    expect(repository.previews, 0);
    expect(repository.removals, 0);
  });
}

Future<void> _pumpApp(
  WidgetTester tester,
  Widget home, {
  Map<String, WidgetBuilder> routes = const {},
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNyxTheme(NyxTheme.paperInk),
      routes: routes,
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

/// 工坊先展示内置插件目录，已安装列表位于其下方，需要滚动到目标。
Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    final scrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(target, 240, scrollable: scrollable);
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

Future<void> _tapAction(WidgetTester tester, String label) async {
  final target = find.text(label);
  if (target.evaluate().isEmpty) {
    final scrollable = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    );
    expect(scrollable, findsOneWidget);
    final position = tester.state<ScrollableState>(scrollable).position;
    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(target, 240, scrollable: scrollable);
    await tester.pumpAndSettle();
  }
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Matcher _packageError(String code) => throwsA(
  isA<PluginPackageException>().having((error) => error.code, 'code', code),
);
