// 验证原生插件事件游标、ABI 清单、版本快照回退及兼容模式下的启停意图。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_event_bus.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/domain/services/plugin_lifecycle_manager.dart';
import 'package:nyx/features/stories/domain/models/chat_runtime_mode.dart';

const _session = 'session-abi-v2';

void main() {
  group('NyxEventBus', () {
    test('fromCursor 严格增量回放后衔接实时事件，无重复或遗漏', () async {
      final now = DateTime.utc(2026, 11, 27);
      final bus = NyxEventBus(clock: () => now);
      addTearDown(bus.dispose);
      final first = bus.publish('message', _session, {'text': '已处理'});
      final second = bus.publish('message', _session, {'text': '待回放'});
      final received = bus
          .subscribe('message', fromCursor: first.cursor)
          .take(3)
          .toList();
      final third = bus.publish('message', _session, {'text': '实时一'});
      final fourth = bus.publish('message', _session, {'text': '实时二'});

      expect(await received, [second, third, fourth]);
      expect(second.timestamp, now);
      expect(bus.latestCursor, fourth.cursor);
      final resumed = bus.subscribe('message', fromCursor: fourth.cursor).first;
      final fifth = bus.publish('message', _session);
      expect(await resumed, same(fifth));
    });

    test('环形缓冲淘汰最旧事件，过期游标只回放仍保留的记录', () async {
      final bus = NyxEventBus(maxEvents: 3);
      addTearDown(bus.dispose);
      final records = [
        for (var index = 0; index < 7; index++)
          bus.publish('message', _session, {'index': index}),
      ];
      expect(bus.bufferedCount, 3);
      expect(bus.earliestCursor, 5);
      expect(bus.latestCursor, 7);
      expect(bus.history, records.sublist(4));
      expect(() => bus.history.clear(), throwsUnsupportedError);
      expect(
        await bus.subscribe('*', fromCursor: 0).take(3).toList(),
        records.sublist(4),
      );
      final next = bus.publish('message', _session);
      expect(next.cursor, 8);
      expect(bus.bufferedCount, 3);
      expect(bus.earliestCursor, 6);
      expect(() => NyxEventBus(maxEvents: 0), throwsArgumentError);
    });

    test('按会话和主题隔离历史与实时流，通配主题仍遵守会话边界', () async {
      final bus = NyxEventBus();
      addTearDown(bus.dispose);
      bus.publish('message', 'session-other');
      final first = bus.publish('message', _session);
      final table = bus.publish('tables.changed', _session);
      final messages = bus
          .subscribe('message', sessionId: _session, fromCursor: 0)
          .take(2)
          .toList();
      final allTopics = bus
          .subscribe('*', sessionId: _session, fromCursor: 0)
          .take(3)
          .toList();
      bus.publish('message', 'session-other');
      final live = bus.publish('message', _session);
      expect(await messages, [first, live]);
      expect(await allTopics, [first, table, live]);
    });

    test('未提供游标时仅接收实时记录，关闭后不再发布或重放', () async {
      final bus = NyxEventBus();
      addTearDown(bus.dispose);
      bus.publish('message', _session);
      final next = bus.subscribe('message').first;
      final live = bus.publish('message', _session);
      expect(await next, same(live));
      bus.dispose();
      expect(bus.isDisposed, isTrue);
      expect(bus.bufferedCount, 0);
      expect(() => bus.publish('message', _session), throwsStateError);
      expect(await bus.subscribe('*', fromCursor: 0).toList(), isEmpty);
    });
  });

  group('PluginManifestV2', () {
    test('完整贡献清单 JSON 往返保留 ABI、全部槽位和五种设置声明', () {
      final manifest = _manifest(
        contributions: PluginContributionManifest(
          slots: PluginSlotId.values,
          permissions: {'ui.render'},
          dependencies: {'base_plugin': '^1.0.0'},
          settingsSchema: [
            PluginSettingField(
              key: 'enabled',
              label: '启用',
              type: PluginSettingFieldType.toggle,
              defaultValue: true,
            ),
            PluginSettingField(
              key: 'name',
              label: '名称',
              type: PluginSettingFieldType.text,
              defaultValue: '测试',
            ),
            PluginSettingField(
              key: 'count',
              label: '数量',
              type: PluginSettingFieldType.number,
              defaultValue: 2,
              min: 1,
              max: 8,
            ),
            PluginSettingField(
              key: 'mode',
              label: '模式',
              type: PluginSettingFieldType.select,
              defaultValue: '手动',
              options: ['手动', '自动'],
            ),
            PluginSettingField(
              key: 'ratio',
              label: '比例',
              type: PluginSettingFieldType.slider,
              defaultValue: 0.5,
            ),
          ],
        ),
      );
      final restored = PluginManifestV2.parseJson(
        jsonEncode(manifest.toJson()),
      );
      expect(restored.toJson(), manifest.toJson());
      expect(restored.abiVersion, NyxPluginHostContext.abiVersion);
      expect(restored.contributions.slots, PluginSlotId.values.toSet());
      expect(
        restored.contributions.settingsSchema.map((field) => field.type),
        PluginSettingFieldType.values,
      );
    });

    for (final entry in <String, Object?>{
      'schemaVersion': 1,
      'abiVersion': 3,
      'version': '1.0',
      'minAppVersion': 'latest',
      'id': '../plugin',
    }.entries) {
      test('拒绝无效清单字段 ${entry.key}', () {
        final json = {..._manifest().toJson(), entry.key: entry.value};
        expect(
          () => PluginManifestV2.fromJson(json),
          _packageError(
            entry.key.endsWith('Version') && entry.value is int
                ? 'abi_v2'
                : 'manifest_v2',
          ),
        );
      });
    }

    test('拒绝未知槽位、重复设置键、非法默认值及坏 JSON', () {
      final json = _manifest().toJson();
      expect(
        () => PluginManifestV2.fromJson({
          ...json,
          'contributions': {
            'slots': ['unknownSlot'],
          },
        }),
        _packageError('manifest_v2'),
      );
      final field = PluginSettingField(
        key: 'flag',
        label: '开关',
        type: PluginSettingFieldType.toggle,
        defaultValue: true,
      );
      expect(
        () => _manifest(
          contributions: PluginContributionManifest(
            settingsSchema: [field, field],
          ),
        ).validate(),
        _packageError('manifest_v2'),
      );
      expect(
        () => _manifest(
          contributions: PluginContributionManifest(
            settingsSchema: [
              PluginSettingField(
                key: 'count',
                label: '数量',
                type: PluginSettingFieldType.number,
                defaultValue: 12,
                max: 10,
              ),
            ],
          ),
        ).validate(),
        _packageError('manifest_v2'),
      );
      for (final raw in ['{broken', '[]', 'null']) {
        expect(
          () => PluginManifestV2.parseJson(raw),
          _packageError('manifest_v2'),
        );
      }
    });
  });

  group('PluginLifecycleManager', () {
    late _LifecycleFixture fixture;
    setUp(() {
      fixture = _LifecycleFixture();
      addTearDown(fixture.dispose);
    });

    test('拒绝 ABI 不匹配、过高最低应用版本和无效应用版本', () async {
      expect(
        () => NyxPluginRelease(
          manifest: _manifest(abiVersion: 1),
          digest: 'a' * 64,
        ),
        _packageError('abi_v2'),
      );
      final before = fixture.manager.snapshot;
      await expectLater(
        fixture.manager.install(_release(minAppVersion: '2.0.0')),
        _packageError('app_version'),
      );
      expect(fixture.manager.snapshot, same(before));
      expect(fixture.runtime.activePluginIds, isEmpty);
      expect(fixture.starts, isEmpty);
      expect(
        () => PluginLifecycleManager(
          runtime: fixture.runtime,
          appVersion: 'broken',
        ),
        _packageError('version'),
      );
    });

    test('升级保留上一版包和不可变快照，回退恢复其设置且只消费一次', () async {
      final first = _release();
      final second = _release(version: '1.1.0', digest: 'b' * 64);
      expect(
        fixture.manager.statusOf(first.manifest.id),
        PluginLifecycleStatus.notInstalled,
      );
      await fixture.manager.install(first);
      final originalHost = fixture.hosts.last;
      await originalHost.settings.set('note', '旧版设置');
      final installed = fixture.manager.snapshot;
      await fixture.manager.upgrade(second);
      final upgraded = fixture.manager.snapshot;
      final entry = upgraded.installations[first.manifest.id]!;
      expect(entry.current, same(second));
      expect(entry.previous, same(first));
      expect(entry.canRollback, isTrue);
      expect(installed.installations[first.manifest.id]!.current, same(first));
      expect(installed.installations[first.manifest.id]!.canRollback, isFalse);
      expect(() => installed.installations.clear(), throwsUnsupportedError);
      await expectLater(originalHost.settings.read(), _staleState());
      expect(await fixture.hosts.last.settings.get<String>('note'), '默认');
      await fixture.hosts.last.settings.set('note', '新版设置');

      await fixture.manager.rollback(first.manifest.id);
      final rolledBack =
          fixture.manager.snapshot.installations[first.manifest.id]!;
      expect(rolledBack.current, same(first));
      expect(rolledBack.previous, isNull);
      expect(rolledBack.enabled, isTrue);
      expect(await fixture.hosts.last.settings.get<String>('note'), '旧版设置');
      expect(fixture.starts, ['1.0.0', '1.1.0', '1.0.0']);
      expect(entry.canRollback, isTrue);
      await expectLater(
        fixture.manager.rollback(first.manifest.id),
        _packageError('rollback'),
      );
    });

    test('相同或降低版本拒绝升级，预发布数字按数值比较', () async {
      await fixture.manager.install(_release(version: '1.0.0-beta.9'));
      await fixture.manager.upgrade(
        _release(version: '1.0.0-beta.10', digest: 'b' * 64),
      );
      for (final version in ['1.0.0-beta.10', '1.0.0-beta.2', '0.9.9']) {
        final before = fixture.manager.snapshot;
        await expectLater(
          fixture.manager.upgrade(_release(version: version)),
          _packageError('version'),
        );
        expect(fixture.manager.snapshot, same(before));
      }
      await fixture.manager.upgrade(
        _release(version: '1.0.0', digest: 'c' * 64),
      );
      expect(
        fixture
            .manager
            .snapshot
            .installations['test_plugin']!
            .current
            .manifest
            .version,
        '1.0.0',
      );
    });

    test('启动失败不提交升级或消费回退快照，既有槽位继续可用', () async {
      final first = _release();
      final second = _release(version: '1.1.0', digest: 'b' * 64);
      await fixture.manager.install(first);
      final before = fixture.manager.snapshot;
      final original = fixture.runtime
          .contributionsFor(PluginSlotId.composerToolbar)
          .single;
      fixture.failingVersion = '1.1.0';
      await expectLater(fixture.manager.upgrade(second), throwsStateError);
      expect(fixture.manager.snapshot, same(before));
      expect(fixture.runtime.isCurrent(original), isTrue);
      fixture.failingVersion = null;
      await fixture.manager.upgrade(second);
      final upgraded = fixture.manager.snapshot;
      fixture.failingVersion = '1.0.0';
      await expectLater(
        fixture.manager.rollback('test_plugin'),
        throwsStateError,
      );
      expect(fixture.manager.snapshot, same(upgraded));
      expect(upgraded.installations['test_plugin']!.previous, same(first));
      expect(
        fixture.runtime
            .contributionsFor(PluginSlotId.composerToolbar)
            .single
            .label,
        '1.1.0',
      );
      fixture.failingVersion = null;
      await fixture.manager.rollback('test_plugin');
      expect(
        fixture.runtime
            .contributionsFor(PluginSlotId.composerToolbar)
            .single
            .label,
        '1.0.0',
      );
    });

    test('快照恢复保留当前与上一版，拒绝跨会话恢复', () async {
      await fixture.manager.install(_release());
      await fixture.manager.upgrade(
        _release(version: '1.1.0', digest: 'b' * 64),
      );
      final saved = fixture.manager.snapshot;
      fixture.runtime.dispose();
      final restored = _LifecycleFixture();
      addTearDown(restored.dispose);
      await restored.manager.restore(saved);
      expect(restored.manager.snapshot, same(saved));
      expect(restored.runtime.activePluginIds, {'test_plugin'});
      await restored.manager.rollback('test_plugin');
      expect(restored.starts, ['1.1.0', '1.0.0']);
      await expectLater(
        restored.manager.restore(
          PluginLifecycleSnapshot(
            sessionId: 'session-other',
            installations: saved.installations,
          ),
        ),
        _packageError('session'),
      );
      expect(restored.manager.snapshot.sessionId, _session);
    });

    test('兼容模式暂停运行但保留启用意图，返回原生模式恢复槽位', () async {
      await fixture.manager.install(_release());
      final host = fixture.hosts.last;
      final button = fixture.runtime
          .contributionsFor(PluginSlotId.composerToolbar)
          .single;
      var revoked = false;
      unawaited(host.revoked.then((_) => revoked = true));
      await fixture.manager.switchMode(ChatRuntimeMode.compatibility);
      final paused = fixture.manager.snapshot;
      final pausedStatus = fixture.manager.statusOf('test_plugin');
      final pausedIds = fixture.runtime.activePluginIds;
      final pausedSlots = fixture.runtime.contributionsFor(
        PluginSlotId.composerToolbar,
      );
      final oldButtonActive = fixture.runtime.isCurrent(button);
      await fixture.manager.switchMode(ChatRuntimeMode.native);

      expect(paused.mode, ChatRuntimeMode.compatibility);
      expect(paused.enabledPluginIds, {'test_plugin'});
      expect(fixture.manager.snapshot.enabledPluginIds, {'test_plugin'});
      expect(
        fixture.manager.statusOf('test_plugin'),
        PluginLifecycleStatus.active,
      );
      expect(fixture.runtime.activePluginIds, {'test_plugin'});
      expect(
        fixture.runtime.contributionsFor(PluginSlotId.composerToolbar),
        hasLength(1),
      );
      // 保留验收断言：当前实现仅切换 mode，尚未实际暂停原生插件。
      expect(
        {
          'status': pausedStatus,
          'activeIds': pausedIds,
          'slots': pausedSlots.length,
          'oldButtonActive': oldButtonActive,
          'revoked': revoked,
          'starts': fixture.starts.length,
        },
        {
          'status': PluginLifecycleStatus.pausedByMode,
          'activeIds': <String>{},
          'slots': 0,
          'oldButtonActive': false,
          'revoked': true,
          'starts': 2,
        },
        reason: '兼容模式应撤销旧租约并暂停槽位，返回原生模式后重新启动',
      );
    });

    test('手动关闭的插件切换模式后不被擅自恢复，关闭状态升级回退仍保留', () async {
      await fixture.manager.install(_release(), enabled: false);
      await fixture.manager.switchMode(ChatRuntimeMode.compatibility);
      await fixture.manager.upgrade(
        _release(version: '1.1.0', digest: 'b' * 64),
      );
      await fixture.manager.rollback('test_plugin');
      await fixture.manager.switchMode(ChatRuntimeMode.native);
      expect(
        fixture.manager.statusOf('test_plugin'),
        PluginLifecycleStatus.disabled,
      );
      expect(fixture.manager.snapshot.enabledPluginIds, isEmpty);
      expect(fixture.starts, isEmpty);
      await fixture.manager.setEnabled('test_plugin', true);
      expect(fixture.runtime.activePluginIds, {'test_plugin'});
      await fixture.manager.setEnabled('test_plugin', false);
      expect(fixture.runtime.activePluginIds, isEmpty);
      expect(
        fixture.manager.snapshot.installations['test_plugin']!.enabled,
        isFalse,
      );
    });
  });
}

Matcher _packageError(String code) => throwsA(
  isA<PluginPackageException>().having((error) => error.code, 'code', code),
);

Matcher _staleState() => throwsA(
  isA<PluginStateException>().having(
    (error) => error.issue,
    'issue',
    PluginStateIssue.stale,
  ),
);

PluginManifestV2 _manifest({
  int abiVersion = 2,
  String version = '1.0.0',
  String minAppVersion = '1.0.0',
  PluginContributionManifest? contributions,
}) => PluginManifestV2(
  abiVersion: abiVersion,
  id: 'test_plugin',
  name: '测试插件',
  version: version,
  minAppVersion: minAppVersion,
  contributions:
      contributions ??
      PluginContributionManifest(
        slots: {PluginSlotId.composerToolbar},
        permissions: {'ui.render'},
        settingsSchema: [
          PluginSettingField(
            key: 'note',
            label: '备注',
            type: PluginSettingFieldType.text,
            defaultValue: '默认',
          ),
        ],
      ),
);

NyxPluginRelease _release({
  String version = '1.0.0',
  String? digest,
  String minAppVersion = '1.0.0',
}) => NyxPluginRelease(
  manifest: _manifest(version: version, minAppVersion: minAppVersion),
  digest: digest ?? 'a' * 64,
  grantedPermissions: {'ui.render'},
);

final class _LifecycleFixture {
  _LifecycleFixture() {
    runtime = NyxPluginRuntimeRegistry(
      sessionId: _session,
      eventBus: bus,
      stateRepository: _MemoryStates(),
      ports: _NoHostCalls(),
      startPlugin: (release, host) {
        if (release.manifest.version == failingVersion) {
          throw StateError('合成启动失败');
        }
        starts.add(release.manifest.version);
        hosts.add(host);
        host.ui.register(
          PluginSlotContribution(
            contributionId: 'version',
            pluginId: host.pluginId,
            slot: PluginSlotId.composerToolbar,
            label: release.manifest.version,
          ),
        );
      },
    );
    manager = PluginLifecycleManager(runtime: runtime, appVersion: '1.5.0+12');
  }

  final bus = NyxEventBus();
  final starts = <String>[];
  final hosts = <NyxPluginHostContext>[];
  String? failingVersion;
  late final NyxPluginRuntimeRegistry runtime;
  late final PluginLifecycleManager manager;

  void dispose() {
    runtime.dispose();
    bus.dispose();
  }
}

final class _MemoryStates implements PluginSessionStateRepository {
  final _values = <(String, String, String), Map<String, String>>{};

  Map<String, String> _for(PluginStateScope scope) => _values.putIfAbsent((
    scope.sessionId,
    scope.pluginId,
    scope.digest,
  ), () => {});

  @override
  Future<Map<String, String>> read(PluginStateScope scope) async =>
      Map.of(_for(scope));

  @override
  Future<String?> get(PluginStateScope scope, String key) async =>
      _for(scope)[key];

  @override
  Future<void> set(
    PluginStateScope scope,
    String key,
    String value, {
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent()) throw const PluginStateException(PluginStateIssue.stale);
    _for(scope)[key] = value;
  }
}

final class _NoHostCalls implements NyxPluginHostPorts {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('不应调用宿主能力：${invocation.memberName}');
}
