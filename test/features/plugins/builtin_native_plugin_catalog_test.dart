// 验证内置插件目录、真实运行时启停、工坊只读预览与会话入口隔离。
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/di/app_plugin_composition.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/plugins/data/repositories/builtin_plugin_preferences.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/builtin_native_plugin_catalog.dart';
import 'package:nyx/features/plugins/domain/services/dynamic_story_events_native_plugin.dart';
import 'package:nyx/features/plugins/domain/services/nyx_event_bus.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/presentation/pages/plugins_page.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_center_overview.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart';
import 'package:nyx/features/stories/presentation/pages/chat_plugins_page.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tavern_helper_plugin/domain/tavern_helper_plugin_ids.dart';

import '../../support/memory_plugin_package_repository.dart';

const _story = DynamicStoryEventsNativePlugin.id;
const _session = 'session-builtin-catalog';

void main() {
  test('内置目录条目清单、摘要、权限及按 ID 查询完整且不可变', () {
    final catalog = AppPluginComposition().catalog;
    const storyPermissions = {
      'chat.read',
      'chat.generate',
      'variables.read',
      'variables.write',
      'prompt.write',
      'events.subscribe',
      'commands.register',
      'ui.render',
    };
    final releases = catalog.buildReleases();
    final ids = catalog.entries.map((entry) => entry.id).toList();
    expect(ids, contains(_story));
    expect(ids.toSet(), hasLength(ids.length));
    expect(
      releases.map((release) => release.digest).toSet(),
      hasLength(ids.length),
    );
    expect(
      catalog.byId(_story)!.manifest.contributions.permissions,
      storyPermissions,
    );
    for (final entry in catalog.entries) {
      expect(entry.validate, returnsNormally);
      expect(entry.manifest.abiVersion, 2);
      expect(entry.manifest.schemaVersion, 2);
      expect(entry.summary, isNotEmpty);
      expect(entry.summary, isNot(contains('requestRaw')));
      expect(entry.replacesStWorkflow, isNotEmpty);
      expect(entry.release.manifest, same(entry.manifest));
      expect(entry.release.digest, matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(
        entry.release.digest,
        sha256
            .convert(utf8.encode('nyx:${entry.id}:${entry.manifest.version}'))
            .toString(),
      );
      expect(
        entry.release.grantedPermissions,
        entry.manifest.contributions.permissions,
      );
      if (entry.manifest.contributions.slots.contains(
        PluginSlotId.pluginSettings,
      )) {
        expect(entry.manifest.contributions.settingsSchema, isNotEmpty);
      }
      expect(
        PluginManifestV2.parseJson(jsonEncode(entry.manifest.toJson()))
            .toJson(),
        entry.manifest.toJson(),
      );
      expect(catalog.byId(entry.id), same(entry));
      expect(
        catalog.buildReleases().firstWhere(
          (release) => release.manifest.id == entry.id,
        ),
        same(entry.release),
      );
    }
    expect(catalog.byId('unknown'), isNull);
    expect(() => catalog.entries.clear(), throwsUnsupportedError);
    expect(() => releases.clear(), throwsUnsupportedError);
    expect(
      AppPluginComposition().catalog.buildReleases().map(
        (release) => release.digest,
      ),
      releases.map((release) => release.digest),
    );
  });

  test('酒馆助手目录声明真实依赖、卡片视图及可撤销运行时', () async {
    final fixture = _RuntimeFixture();
    addTearDown(fixture.dispose);
    final catalog = fixture.catalog;
    final helper = catalog.byId(TavernHelperPluginIds.manifestId)!;
    expect(
      helper.manifest.contributions.dependencies,
      TavernHelperPluginIds.dependencies().dependencies,
    );
    expect(helper.manifest.contributions.settingsSchema, isEmpty);
    expect(helper.cardProtocols, {
      'nyxNative',
      ...TavernHelperPluginIds.protocols,
    });
    expect(helper.cardSurface, isNotNull);
    for (final protocol in helper.cardProtocols) {
      expect(catalog.cardSurfaceFor(protocol), same(helper));
    }
    expect(catalog.cardSurfaceFor('unknown-protocol'), isNull);
    expect(fixture.runtime.activePluginIds, isEmpty);
    const request = NyxCardRuntimeRequest(
      cardId: 'card-tavern-helper',
      protocol: 'tavernCompatibility',
      requires: TavernHelperPluginIds.manifestId,
    );
    expect(fixture.runtime.cardRuntimeFor(request)?.runtime, isNull);
    await fixture.runtime.reconcile(catalog.buildReleases());
    final registration = fixture.runtime.cardRuntimes.singleWhere(
      (item) => item.pluginId == TavernHelperPluginIds.manifestId,
    );
    expect(registration.value.protocols, TavernHelperPluginIds.protocols);
    expect(
      fixture.runtime.cardRuntimeFor(request)?.runtime,
      same(registration.value),
    );
    expect(() => registration.value.attach(request), returnsNormally);
    expect(fixture.ports.writes, 0);
    expect(fixture.states.writes, 0);
    await fixture.runtime.reconcile(const []);
    expect(fixture.runtime.cardRuntimeFor(request)?.runtime, isNull);
    expect(fixture.runtime.cardRuntimes, isEmpty);
  });

  test('目录拒绝重复 ID、非法文案、ABI、设置和发布摘要', () {
    final entry = AppPluginComposition().catalog.entries.first;
    expect(
      () => BuiltinNativePluginCatalog(entries: [entry, entry]),
      throwsA(isA<PluginPackageException>()),
    );
    for (final invalid in ['', ' ', '摘要\n换行', '摘要\x7f', ' 摘要', '字' * 241]) {
      expect(
        () => BuiltinNativePluginEntry(
          manifest: entry.manifest,
          entrypoint: entry.entrypoint,
          summary: invalid,
          replacesStWorkflow: entry.replacesStWorkflow,
        ),
        throwsA(isA<PluginPackageException>()),
      );
    }
    expect(
      () => BuiltinNativePluginEntry(
        manifest: entry.manifest,
        entrypoint: entry.entrypoint,
        summary: entry.summary,
        replacesStWorkflow: '字' * 161,
      ),
      throwsA(isA<PluginPackageException>()),
    );
    for (final manifest in [
      PluginManifestV2(
        id: _story,
        name: '旧 ABI',
        version: '1.0.0',
        minAppVersion: '1.0.0',
        abiVersion: 1,
      ),
      PluginManifestV2(
        id: _story,
        name: '非法设置',
        version: '1.0.0',
        minAppVersion: '1.0.0',
        contributions: PluginContributionManifest(
          settingsSchema: [
            PluginSettingField(
              key: 'bad',
              label: '非法设置',
              type: PluginSettingFieldType.toggle,
              defaultValue: 'true',
            ),
          ],
        ),
      ),
    ]) {
      expect(
        () => BuiltinNativePluginEntry(
          manifest: manifest,
          entrypoint: entry.entrypoint,
          summary: entry.summary,
          replacesStWorkflow: entry.replacesStWorkflow,
        ),
        throwsA(isA<PluginPackageException>()),
      );
    }
    expect(
      () => NyxPluginRelease(manifest: entry.manifest, digest: 'not-a-digest'),
      throwsA(isA<PluginPackageException>()),
    );
  });

  test('真实注册表一次拉起内置插件，撤销槽位、命令、提示与旧租约', () async {
    final fixture = _RuntimeFixture();
    addTearDown(fixture.dispose);
    final runtime = fixture.runtime;
    final releases = fixture.catalog.buildReleases();
    await runtime.reconcile(releases);
    expect(runtime.activePluginIds, fixture.catalogIds);
    expect(fixture.ports.rawRequests, 0);
    expect(fixture.ports.writes, 0);
    expect(fixture.states.writes, 0);
    expect(runtime.promptInjections.values.expand((items) => items), isEmpty);
    final settingsItems = runtime.contributionsFor(PluginSlotId.pluginSettings);
    expect(settingsItems.map((item) => item.pluginId).toSet(), {
      for (final entry in fixture.catalog.entries)
        if (entry.manifest.contributions.slots.contains(
          PluginSlotId.pluginSettings,
        ))
          entry.id,
    });
    for (final item in settingsItems) {
      final settings = runtime.settingsFor(item)!;
      final defaults = await settings.read();
      expect(defaults, {
        for (final field in settings.fields) field.key: field.defaultValue,
      });
    }
    final revision = runtime.revision;
    await runtime.reconcile(fixture.catalog.buildReleases());
    expect(runtime.revision, revision);

    final storyEvent = runtime.commands[_story]!['story_event']!;
    await storyEvent.action({});
    expect(fixture.ports.rawRequests, 1);
    expect(runtime.promptInjections[_story]!.single.ephemeral, isTrue);
    expect(fixture.ports.prompts, hasLength(1));
    final staleSettings = runtime.settingsFor(settingsItems.first)!;

    await runtime.reconcile(const []);
    await _drain();
    expect(runtime.activePluginIds, isEmpty);
    expect(runtime.commands, isEmpty);
    expect(runtime.promptInjections, isEmpty);
    expect(runtime.overlay, isNull);
    expect(fixture.ports.prompts, isEmpty);
    for (final slot in PluginSlotId.values) {
      expect(runtime.contributionsFor(slot), isEmpty);
    }
    for (final item in settingsItems) {
      expect(runtime.settingsFor(item), isNull);
    }
    await expectLater(
      storyEvent.action({}),
      throwsA(isA<PluginStateException>()),
    );
    await expectLater(
      staleSettings.read(),
      throwsA(isA<PluginStateException>()),
    );
    final reads = fixture.ports.reads;
    final writes = fixture.ports.writes;
    for (final topic in [
      'tables.changed',
      'chat.reply.completed',
      'chat.swipe.changed',
    ]) {
      fixture.bus.publish(topic, _session);
    }
    await _drain();
    expect(fixture.ports.reads, reads);
    expect(fixture.ports.writes, writes);
    expect(fixture.ports.rawRequests, 1);
    await runtime.reconcile(releases);
    expect(runtime.activePluginIds, fixture.catalogIds);
  });

  test('MVU 租约撤销后卸载本会话投影，其他会话不受影响', () async {
    final fixture = _RuntimeFixture();
    addTearDown(fixture.dispose);
    await fixture.runtime.reconcile(fixture.catalog.buildReleases());
    expect(ReplyVariableProjection.isInstalledFor(_session), isTrue);
    expect(
      ReplyVariableProjection.createProjector(sessionId: _session),
      isNotNull,
    );
    expect(ReplyVariableProjection.isInstalledFor('session-other'), isFalse);
    await fixture.runtime.reconcile(const []);
    await _drain();
    expect(ReplyVariableProjection.isInstalledFor(_session), isFalse);
    expect(
      ReplyVariableProjection.createProjector(sessionId: _session),
      isNull,
    );
  });

  test('目录启动拒绝被替换的发布标识并保留已运行插件', () async {
    final fixture = _RuntimeFixture();
    addTearDown(fixture.dispose);
    await fixture.runtime.reconcile(fixture.catalog.buildReleases());
    final entry = fixture.catalog.entries.last;
    await expectLater(
      fixture.runtime.activate(
        NyxPluginRelease(
          manifest: entry.manifest,
          digest: 'f' * 64,
          grantedPermissions: entry.manifest.contributions.permissions,
        ),
      ),
      throwsA(isA<PluginPackageException>()),
    );
    expect(fixture.runtime.activePluginIds, fixture.catalogIds);
    expect(
      fixture.runtime.contributionsFor(PluginSlotId.pluginSettings).length,
      fixture.catalog.entries
          .where(
            (entry) => entry.manifest.contributions.slots.contains(
              PluginSlotId.pluginSettings,
            ),
          )
          .length,
    );
  });

  testWidgets('工坊列出内置原生插件并只读预览能力和声明式设置', (tester) async {
    final repository = MemoryPluginPackageRepository();
    final builtinPlugins = _builtinPlugins();
    final enabledIds = builtinPlugins.enabledIds;
    await _pumpApp(
      tester,
      PluginsPage(repository: repository, builtinPlugins: builtinPlugins),
    );
    expect(find.text('Nyx 原生插件'), findsOneWidget);
    expect(find.text('内置能力'), findsOneWidget);
    expect(find.byType(PluginCenterOverview), findsOneWidget);
    for (final entry in builtinPlugins.catalog.entries) {
      final button = find.byKey(ValueKey('builtin-native-preview-${entry.id}'));
      expect(
        find.descendant(
          of: find.byType(PluginCenterOverview),
          matching: button,
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      for (final text in [
        entry.manifest.name,
        'v${entry.manifest.version}',
        entry.summary,
        '启用此插件',
      ]) {
        expect(
          find.descendant(of: dialog, matching: find.text(text)),
          findsOneWidget,
        );
      }
      final settings = entry.manifest.contributions.settingsSchema;
      expect(
        find.descendant(of: dialog, matching: find.text('可调选项（在会话中生效）')),
        settings.isEmpty ? findsNothing : findsOneWidget,
      );
      for (final field in settings) {
        final row = find.ancestor(
          of: find.descendant(of: dialog, matching: find.text(field.label)),
          matching: find.byType(Row),
        );
        expect(row, findsOneWidget);
        for (final text in [
          field.label,
          if (field.description != null) field.description!,
          switch (field.defaultValue) {
            true => '默认开启',
            false => '默认关闭',
            null => '未设置',
            final value => value.toString(),
          },
        ]) {
          expect(
            find.descendant(of: row, matching: find.text(text)),
            findsOneWidget,
          );
        }
      }
      expect(
        find.descendant(of: dialog, matching: find.byType(TextField)),
        findsNothing,
      );
      expect(
        find.descendant(of: dialog, matching: find.byType(Slider)),
        findsNothing,
      );
      final enabledSwitch = find.descendant(
        of: dialog,
        matching: find.byType(Switch),
      );
      expect(enabledSwitch, findsOneWidget);
      expect(tester.widget<Switch>(enabledSwitch).value, entry.defaultEnabled);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    }
    expect(builtinPlugins.enabledIds, enabledIds);
    expect(repository.previews, 0);
    expect(repository.confirms, 0);
    expect(repository.removals, 0);
    expect(repository.installed, isEmpty);
  });

  testWidgets('工坊目录保留包安装、搜索、清空和卸载流程', (tester) async {
    final repository = MemoryPluginPackageRepository();
    final builtinPlugins = _builtinPlugins();
    await _pumpApp(
      tester,
      PluginsPage(
        repository: repository,
        builtinPlugins: builtinPlugins,
        picker: () async => Uint8List(1),
      ),
    );
    await tester.tap(find.byKey(const Key('plugins-install-menu')));
    await tester.pumpAndSettle();
    await _tapAction(tester, '从本地文件安装');
    expect(repository.previews, 1);
    expect(repository.confirms, 0);
    expect(repository.installed, isEmpty);
    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    expect(
      find.descendant(
        of: dialog,
        matching: find.text(samplePluginManifest.name),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('所需权限')),
      findsOneWidget,
    );
    for (final capability in samplePluginManifest.capabilities) {
      expect(
        find.descendant(of: dialog, matching: find.text(capability.label)),
        findsOneWidget,
      );
    }
    await _tapAction(tester, '确认安装');
    expect(repository.confirms, 1);
    expect(repository.lastGrants, samplePluginManifest.capabilities);
    await tester.enterText(find.byType(TextField), 'sample');
    await tester.pumpAndSettle();
    expect(find.byType(PluginCenterOverview), findsNothing);
    expect(find.text('本地插件'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pumpAndSettle();
    expect(find.text('未找到匹配插件'), findsOneWidget);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(PluginCenterOverview), findsOneWidget);
    await _tapAction(tester, '卸载');
    await _tapAction(tester, '确认卸载');
    expect(repository.removals, 1);
    expect(find.text('暂无插件'), findsOneWidget);
    expect(find.text('Nyx 原生插件'), findsOneWidget);
  });

  for (final hasInstalled in [false, true]) {
    testWidgets('会话${hasInstalled ? '有包' : '空列表'}时隔离工坊目录及全局操作', (tester) async {
      final repository = MemoryPluginPackageRepository();
      if (hasInstalled) repository.installed.add(samplePluginInstallation());
      var grantChanges = 0;
      await _pumpApp(
        tester,
        PluginsPage(repository: repository, builtinPlugins: _builtinPlugins()),
        routes: {
          '/session': (_) => ChatPluginsPage(
            repository: repository,
            grants: const [],
            canChange: true,
            onChanged: (_) async {
              grantChanges++;
              return true;
            },
          ),
        },
      );
      Navigator.of(tester.element(find.byType(PluginsPage)))
          .pushNamed('/session');
      await tester.pumpAndSettle();
      expect(find.text('会话插件'), findsOneWidget);
      expect(find.byType(PluginCenterOverview), findsNothing);
      for (final label in [
        'Nyx 原生插件',
        '详情',
        '安装',
        '从本地文件安装',
        '从链接安装 (.tpg)',
        '卸载',
        '插件中心',
      ]) {
        expect(find.text(label), findsNothing);
      }
      expect(grantChanges, 0);
      expect(repository.previews, 0);
      expect(repository.confirms, 0);
      expect(repository.removals, 0);
    });
  }

  testWidgets('窄屏双倍文字可滚动预览所有内置设置', (tester) async {
    await _pumpApp(
      tester,
      PluginsPage(
        repository: MemoryPluginPackageRepository(),
        builtinPlugins: _builtinPlugins(),
      ),
      width: 320,
      textScale: 2,
    );
    final button = find.byKey(const ValueKey('builtin-native-preview-$_story'));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('事件提示深度'));
    await tester.pumpAndSettle();
    expect(find.text('事件提示深度').hitTestable(), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

BuiltinPluginPreferencesController _builtinPlugins() {
  final controller = BuiltinPluginPreferencesController(
    catalog: AppPluginComposition().catalog,
  );
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _pumpApp(
  WidgetTester tester,
  Widget home, {
  double width = 400,
  double height = 900,
  double textScale = 1,
  Map<String, WidgetBuilder> routes = const {},
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildNyxTheme(NyxTheme.paperInk),
      routes: routes,
      home: home,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
    ),
  );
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

Future<void> _drain() async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

final class _RuntimeFixture {
  _RuntimeFixture() {
    runtime = NyxPluginRuntimeRegistry(
      sessionId: _session,
      eventBus: bus,
      stateRepository: states,
      ports: ports,
      startPlugin: catalog.startPlugin,
    );
  }
  final catalog = AppPluginComposition().catalog;
  late final catalogIds = {for (final entry in catalog.entries) entry.id};
  final bus = NyxEventBus();
  final states = _States();
  final ports = _Ports();
  late final NyxPluginRuntimeRegistry runtime;

  void dispose() {
    runtime.dispose();
    bus.dispose();
  }
}

final class _States implements PluginSessionStateRepository {
  int writes = 0;
  @override
  Future<Map<String, String>> read(PluginStateScope scope) async => {};
  @override
  Future<String?> get(PluginStateScope scope, String key) async => null;
  @override
  Future<void> set(
    PluginStateScope scope,
    String key,
    String value, {
    required bool Function() isCurrent,
  }) async {
    writes++;
    throw StateError('目录启动及预览不应保存设置');
  }
}

final class _Ports
    implements
        NyxPluginHostPorts,
        NyxPluginScopedVariablePorts,
        NyxPluginPromptPorts,
        NyxPluginRawGenerationPorts,
        NyxPluginTableReviewPorts {
  int reads = 0, writes = 0, rawRequests = 0, tableReads = 0, managerOpens = 0;
  final prompts = <(String, String), NyxPromptInjection>{};
  final scopes = <NyxVariableScope, Map<String, Object?>>{};

  void _check(NyxPluginAccess access) {
    expect(access.isCurrent, isTrue);
    expect(access.sessionId, _session);
  }

  @override
  Future<List<NyxPluginMessage>> readMessages(
    NyxPluginAccess access, {
    required int limit,
  }) async {
    _check(access);
    reads++;
    return [];
  }

  @override
  Future<Map<String, Object?>> readScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
  ) async {
    _check(access);
    reads++;
    return Map.of(scopes[scope] ?? {});
  }

  @override
  Future<void> replaceScope(
    NyxPluginAccess access,
    NyxVariableScope scope,
    Map<String, Object?> values,
  ) async {
    _check(access);
    writes++;
    scopes[scope] = Map.of(values);
  }

  @override
  Future<TableDocument?> tableSnapshot(
    NyxPluginAccess access,
    String table,
  ) async {
    _check(access);
    reads++;
    tableReads++;
    return null;
  }

  @override
  Future<void> openTables(NyxPluginAccess access) async {
    _check(access);
    managerOpens++;
  }

  @override
  Future<void> injectPrompt(
    NyxPluginAccess access,
    NyxPromptInjection injection,
  ) async {
    _check(access);
    writes++;
    prompts[(access.pluginId, injection.key)] = injection;
  }

  @override
  Future<void> uninjectPrompt(NyxPluginAccess access, String key) async {
    // 撤销租约后的宿主清理仍须移除原插件提示。
    prompts.remove((access.pluginId, key));
  }

  @override
  Future<String?> requestRaw(
    NyxPluginAccess access,
    NyxRawGenerationRequest request,
  ) async {
    _check(access);
    rawRequests++;
    return '{"title":"旧信","event":"旅人递来一封等待回应的旧信。"}';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('目录生命周期不应调用其他端口：${invocation.memberName}');
}
