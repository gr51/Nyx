// 验证应用目录与显式样例经真实聊天宿主完成注册、独立推演、提示消费及租约回收。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/di/app_plugin_composition.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/models/plugin_session_policy.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/builtin_native_plugin_catalog.dart';
import 'package:nyx/features/plugins/domain/services/dynamic_story_events_native_plugin.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/domain/services/plugin_model_generation_repository.dart';
import 'package:nyx/features/plugins/domain/services/sample_table_tracker_plugin.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/stories/domain/repositories/global_variable_repository.dart';
import 'package:nyx/features/stories/domain/models/variable_snapshot.dart';
import 'package:nyx/features/stories/presentation/services/chat_native_plugin_host.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/tables/data/repositories/sqlite_table_repository.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart';
import 'package:nyx/features/tavern_format_plugin/domain/tavern_format_plugin_ids.dart';
import 'package:nyx/features/tables/domain/models/table_schema.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../tables/in_memory_sqlite_document_store.dart';

const _session = 'session-builtin';
const _other = 'session-builtin-other';
const _table = SampleTableTrackerPlugin.id;
const _story = DynamicStoryEventsNativePlugin.id;
final _catalog = AppPluginComposition().catalog;
final _catalogIds = {for (final entry in _catalog.entries) entry.id};
final _tableTrackerRegistration = ChatNativePluginRegistration(
  release: NyxPluginRelease(
    manifest: SampleTableTrackerPlugin.manifest(),
    digest: 'a' * 64,
  ),
  start: SampleTableTrackerPlugin.start,
);
const _event = '{"title":"林间旧信","event":"旅人递来一封尚未拆开的旧信。"}';

final _stale = isA<PluginStateException>().having(
  (error) => error.issue,
  'issue',
  PluginStateIssue.stale,
);

void main() {
  test('目录工厂保留可信发布与权限，返回不可变列表且不包含已融入长期记忆的表格追踪器', () {
    final catalog = _catalog;
    final registrations = ChatNativePluginHost.builtinRegistrations(
      catalog: catalog,
    );
    final ids = registrations.map((item) => item.release.manifest.id).toList();
    expect(ids, contains(_story));
    expect(ids, isNot(contains(_table)));
    expect(ids.toSet(), hasLength(ids.length));
    expect(ids.toSet(), _catalogIds);
    for (final item in registrations) {
      final entry = catalog.byId(item.release.manifest.id)!;
      expect(item.release.digest, entry.release.digest);
      expect(item.release.manifest.toJson(), entry.manifest.toJson());
      expect(item.release.grantedPermissions, entry.release.grantedPermissions);
    }
    expect(() => registrations.clear(), throwsUnsupportedError);
    expect(
      ChatNativePluginHost.builtinRegistrations(
        catalog: BuiltinNativePluginCatalog(entries: [catalog.entries.last]),
      ).single.release,
      same(catalog.entries.last.release),
    );
  });

  testWidgets('显式注入表格样例时仅启动该插件，不启动应用目录插件', (tester) async {
    final fixture = await _mount(
      tester,
      includeBuiltinCatalog: false,
      plugins: [_tableTrackerRegistration],
    );
    await fixture.host.start();
    await tester.pumpAndSettle();
    expect(fixture.host.registry.activePluginIds, {_table});
    expect(ReplyVariableProjection.isInstalled, isFalse);
    expect(find.text('表格 · 0'), findsOneWidget);
    expect(find.text('动态事件设置'), findsNothing);
    expect(fixture.generation.calls, isEmpty);
    expect(fixture.host.activePromptInjections(), isEmpty);
  });

  testWidgets('显式注册工厂支持目录插件，目录不自动注册表格样例', (tester) async {
    final fixture = await _mount(
      tester,
      includeBuiltinCatalog: false,
      plugins: ChatNativePluginHost.builtinRegistrations(catalog: _catalog),
    );
    await fixture.host.start();
    await fixture.host.start();
    expect(fixture.host.registry.activePluginIds, _catalogIds);
    expect(
      fixture.host.registry
          .contributionsFor(PluginSlotId.pluginSettings)
          .map((item) => item.pluginId)
          .toSet(),
      {
        for (final entry in _catalog.entries)
          if (entry.manifest.contributions.slots.contains(
            PluginSlotId.pluginSettings,
          ))
            entry.id,
      },
    );
    expect(fixture.generation.calls, isEmpty);
    expect(fixture.host.activePromptInjections(), isEmpty);
    // MVU 插件随内置目录启动后才提供投影，租约撤销后核心退回普通变量。
    expect(ReplyVariableProjection.isInstalled, isTrue);
    expect(ReplyVariableProjection.isInstalledFor(_session), isTrue);
    expect(ReplyVariableProjection.isInstalledFor(_other), isFalse);
    fixture.host.dispose();
    await _drain(tester);
    expect(ReplyVariableProjection.isInstalled, isFalse);
    expect(
      ReplyVariableProjection.createProjector(sessionId: _session),
      isNull,
    );

    final withoutTable = await _mount(tester);
    await withoutTable.host.start();
    expect(withoutTable.host.registry.activePluginIds, _catalogIds);
    // 第二个宿主显式回收，避免 MVU 撤销回调排在测试退场后的 fake 微任务里，
    // 污染下一个用例的静态投影状态。
    withoutTable.host.dispose();
    await _drain(tester);
    expect(ReplyVariableProjection.isInstalled, isFalse);
  });

  testWidgets('只启动已启用的内置插件，停用插件不进入会话宿主', (tester) async {
    final enabled = {
      _story,
      TavernFormatPluginIds.manifestId,
      TavernFormatPluginIds.tavernHelperManifestId,
    };
    final registrations = ChatNativePluginHost.builtinRegistrations(
      catalog: _catalog,
      enabledIds: enabled,
    );
    expect(
      registrations.map((item) => item.release.manifest.id).toSet(),
      enabled,
    );
    final fixture = await _mount(
      tester,
      includeBuiltinCatalog: false,
      plugins: registrations,
    );
    await fixture.host.start();
    expect(fixture.host.registry.activePluginIds, enabled);
    // MVU 已停用：既不注册运行时，也不为该会话安装变量投影。
    expect(
      fixture.host.registry.activePluginIds,
      isNot(contains(TavernFormatPluginIds.mvuManifestId)),
    );
    expect(ReplyVariableProjection.isInstalledFor(_session), isFalse);
    expect(
      ReplyVariableProjection.createProjector(sessionId: _session),
      isNull,
    );
  });

  testWidgets('自动注册与显式注册以及显式列表内部的重复 ID 均被拒绝', (tester) async {
    final registrations = ChatNativePluginHost.builtinRegistrations(
      catalog: _catalog,
    );
    for (final id in _catalogIds) {
      await expectLater(
        _mount(
          tester,
          plugins: [
            registrations.singleWhere((item) => item.release.manifest.id == id),
          ],
        ),
        throwsArgumentError,
      );
    }
    await expectLater(
      _mount(
        tester,
        includeBuiltinCatalog: false,
        plugins: [_tableTrackerRegistration, _tableTrackerRegistration],
      ),
      throwsArgumentError,
    );
    await expectLater(
      _mount(
        tester,
        includeBuiltinCatalog: false,
        plugins: [registrations.last, registrations.last],
      ),
      throwsArgumentError,
    );
  });

  testWidgets('真实回复完成推进动态事件回合且保持其他会话隔离', (tester) async {
    final fixture = await _mount(tester);
    await fixture.host.start();
    expect(fixture.host.registry.activePluginIds, _catalogIds);
    expect(fixture.model.send('继续旅途'), isTrue);
    await tester.pump();
    fixture.generation.calls.single
      ..text('你在林间发现了一封旧信。')
      ..finish();
    await tester.pumpAndSettle();

    // 由聊天模型发布真实完成事件，验证动态事件插件接收到回合推进。
    expect(fixture.model.completedReplySerial, 1);
    final saved = fixture.sessions.records[_session]!.messageStream;
    expect(saved.messages.last.role, ChatMessageRole.assistant);
    expect(saved.messages.last.mes, '你在林间发现了一封旧信。');
    final record =
        saved.chatVariables[DynamicStoryEventsNativePlugin.variableKey] as Map;
    expect(record['turn'], 1);
    expect(fixture.generation.calls, hasLength(1));
    expect(fixture.host.activePromptInjections(), isEmpty);
    expect(
      fixture.sessions.records[_other]!.messageStream.chatVariables,
      isEmpty,
    );
  });

  test('命令与槽位动作通过真实 requestRaw 推演，事件进入下一轮请求且成功后消费', () async {
    final fixture = await _mount(null);
    await fixture.host.start();
    final turns = fixture.model.currentSession!.turns.length;
    final draft = fixture.model.draft;
    await _completeRaw(
      fixture,
      () async => fixture.command(_story, 'story_event').action({}),
    );
    final raw = fixture.generation.calls.single;
    expect(raw.messages.first.role, ChatMessageRole.system);
    expect(raw.messages.first.content, contains('你是剧情事件策划'));
    expect(raw.messages.last.content, '为下一轮提供一个可自然融入的事件。');
    expect(raw.sampling.maxTokens, 768);
    expect(fixture.model.currentSession!.turns, hasLength(turns));
    expect(fixture.model.draft, draft);
    await _drain();
    var event = fixture.host.activePromptInjections().single;
    expect(event.ephemeral, isTrue);
    expect(event.content, contains('林间旧信'));
    expect(
      fixture.sessions.records[_session]!.messageStream.chatVariables,
      contains(DynamicStoryEventsNativePlugin.variableKey),
    );

    await fixture.command(_story, 'cancel_story_event').action({});
    expect(fixture.host.activePromptInjections(), isEmpty);
    final action = fixture.host.registry
        .contributionsFor(PluginSlotId.composerSuggestions)
        .singleWhere((item) => item.pluginId == _story);
    await _completeRaw(
      fixture,
      () => fixture.host.registry.runAction(action, {}),
    );
    expect(fixture.generation.calls, hasLength(2));
    event = fixture.host.activePromptInjections().single;
    final preview = await fixture.model.previewCurrentRequest(
      fixture.model.capturePromptPreview()!,
    );
    expect(preview!.requestText, contains(event.content));
    expect(fixture.host.activePromptInjections(), contains(event));
    expect(fixture.consumed, isEmpty);

    expect(fixture.model.send('我接过旧信'), isTrue);
    await _drain();
    expect(fixture.generation.calls, hasLength(3));
    final chat = fixture.generation.calls.last;
    expect(chat.messages.map((item) => item.content), contains(event.content));
    chat
      ..text('你接过信，封口仍然完好。')
      ..finish();
    await _drain();
    expect(fixture.consumed.expand((items) => items), contains(event));
    expect(
      fixture.host.activePromptInjections().where((item) => item.ephemeral),
      isEmpty,
    );
    expect(fixture.model.currentSession!.turns, hasLength(turns + 1));
    expect(fixture.model.send('查看封口'), isTrue);
    await _drain();
    final next = fixture.generation.calls.last;
    expect(
      next.messages.map((item) => item.content),
      isNot(contains(event.content)),
    );
    next
      ..text('封口印着一片竹叶。')
      ..finish();
    await _drain();
    expect(fixture.sessions.records[_other]!.draft, '另一会话草稿');
  });

  for (final cleanup in ['停用', '切换会话', '销毁宿主']) {
    test('$cleanup 回收两款插件的全部贡献、旧命令和待完成的裸请求', () async {
      final fixture = await _mount(null);
      await fixture.host.start();
      final storyEvent = fixture.command(_story, 'story_event');
      final settingsItems = fixture.host.registry.contributionsFor(
        PluginSlotId.pluginSettings,
      );
      final settings = settingsItems
          .map(fixture.host.registry.settingsFor)
          .toList();
      await _completeRaw(
        fixture,
        () async => fixture.command(_story, 'story_event').action({}),
      );
      expect(fixture.host.activePromptInjections(), hasLength(1));
      final pending = fixture.command(_story, 'story_event').action({});
      final rejected = expectLater(pending, throwsA(_stale));
      await _drain();
      final raw = fixture.generation.calls.last;
      switch (cleanup) {
        case '停用':
          for (final id in _catalogIds) {
            await fixture.host.registry.pause(id);
          }
        case '切换会话':
          fixture.model.openSession(_other);
        case '销毁宿主':
          fixture.host.dispose();
      }
      await rejected.timeout(const Duration(seconds: 3));
      await _drain();
      await _expectClean(fixture.host);
      expect(raw.cancellations, greaterThan(0));
      for (final item in settingsItems) {
        expect(fixture.host.registry.settingsFor(item), isNull);
      }
      for (final setting in settings) {
        await expectLater(setting!.read(), throwsA(_stale));
      }
      await expectLater(storyEvent.action({}), throwsA(_stale));
      raw
        ..text(_event)
        ..finish();
      await _drain();
      await _expectClean(fixture.host);
      expect(
        fixture.sessions.records[_other]!.messageStream.chatVariables,
        isEmpty,
      );
      expect(fixture.sessions.records[_other]!.draft, '另一会话草稿');
      if (cleanup == '停用') {
        await fixture.host.registry.reconcile(
          ChatNativePluginHost.builtinRegistrations(catalog: _catalog)
              .map((item) => item.release),
        );
        await _completeRaw(
          fixture,
          () async => fixture.command(_story, 'story_event').action({}),
        );
        await _drain();
        expect(fixture.host.registry.activePluginIds, _catalogIds);
        expect(fixture.host.activePromptInjections(), hasLength(1));
        await expectLater(storyEvent.action({}), throwsA(_stale));
      } else if (cleanup == '切换会话') {
        fixture.model.openSession(_session);
        await fixture.host.start();
        await _expectClean(fixture.host);
      }
    });
  }
}

Future<void> _expectClean(ChatNativePluginHost host) async {
  expect(host.registry.activePluginIds, isEmpty);
  expect(host.registry.commands, isEmpty);
  expect(host.registry.promptInjections, isEmpty);
  expect(host.registry.overlay, isNull);
  expect(await host.activePromptContributions(), isEmpty);
  expect(host.activePromptInjections(), isEmpty);
  expect(host.activeVariables(), isEmpty);
  for (final slot in PluginSlotId.values) {
    expect(host.registry.contributionsFor(slot), isEmpty, reason: slot.id);
  }
}

Future<void> _completeRaw(
  _Fixture fixture,
  Future<void> Function() start,
) async {
  final before = fixture.generation.calls.length;
  final pending = start();
  await _drain();
  expect(fixture.generation.calls, hasLength(before + 1));
  fixture.generation.calls.last
    ..text(_event)
    ..finish();
  await pending.timeout(const Duration(seconds: 3));
}

/// widget 测试运行在 fake async 中，零时长定时器只有 pump 才会推进；
/// 纯 Dart 测试仍走真实事件循环。
Future<void> _drain([WidgetTester? tester]) async {
  for (var i = 0; i < 12; i++) {
    if (tester != null) {
      await tester.pump();
    } else {
      await Future<void>.delayed(Duration.zero);
    }
  }
}

final class _Fixture {
  _Fixture(
    this.host,
    this.model,
    this.sessions,
    this.generation,
    this.global,
    this.consumed,
  );
  final ChatNativePluginHost host;
  final ChatViewModel model;
  final MemoryChatSessionRepository sessions;
  final MemoryChatGenerationRepository generation;
  final _GlobalVariables global;
  final List<List<NyxPromptInjection>> consumed;

  NyxPluginCommand command(String pluginId, String name) =>
      host.registry.commands[pluginId]![name]!;
}

Future<_Fixture> _mount(
  WidgetTester? tester, {
  bool includeBuiltinCatalog = true,
  List<ChatNativePluginRegistration> plugins = const [],
}) async {
  final sessions = MemoryChatSessionRepository();
  // 会话策略默认逐次确认；测试直接验证可信档位下的推演与回收。
  sessions.records[_session] = storageSnapshot(
    id: _session,
    draft: '当前会话草稿',
  ).copyWith(pluginGenerationMode: PluginGenerationMode.trusted);
  sessions.records[_other] = storageSnapshot(id: _other, draft: '另一会话草稿');
  final connections = MemoryModelConnectionRepository()
    ..connection = const ModelConnection(
      baseUrl: 'https://example.invalid/v1',
      apiKey: 'synthetic-test-key',
      modelId: 'builtin-test-model',
    );
  final generation = MemoryChatGenerationRepository();
  final global = _GlobalVariables();
  final consumed = <List<NyxPromptInjection>>[];
  ChatNativePluginHost? host;
  var mounted = tester == null;
  late BuildContext context;
  final model = ChatViewModel(
    connections: connections,
    generation: _PluginPortGeneration(generation),
    sessions: _GuardedSessions(sessions),
    globalVariables: global,
    nativePluginPrompts: () => host?.activePromptContributions() ?? const [],
    nativePluginInjections: () => host?.activePromptInjections() ?? const [],
    consumeNativePluginEphemeral: (used) {
      consumed.add(used);
      host?.consumeEphemeralPrompts(used);
    },
    nativePluginVariables: () => host?.activeVariables() ?? const {},
  );
  final store = InMemorySqliteDocumentStore(
    now: () => DateTime.utc(2026, 1, 1),
  );
  final tables = SqliteTableRepository(store: store);
  addTearDown(() async {
    host?.dispose();
    model.dispose();
    await generation.dispose();
    await tables.dispose();
    await store.close();
  });
  await model.ready;
  model.openSession(_session);
  await tables.createTable(
    _session,
    TableSchema(
      id: SampleTableTrackerPlugin.defaultTable,
      name: '背包',
      columns: const [
        TableColumn(id: 'name', name: '名称', type: TableColumnType.text),
      ],
    ),
  );
  final currentHost = host = ChatNativePluginHost(
    model: model,
    sessionId: _session,
    states: _States(),
    tables: () => tables,
    context: () => context,
    isCurrent: () => mounted && (tester == null || context.mounted),
    includeBuiltinCatalog: includeBuiltinCatalog,
    builtinCatalog: _catalog,
    plugins: plugins,
  );
  if (tester != null) {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (value) {
            context = value;
            mounted = true;
            return Scaffold(
              body: PluginSlotScope(
                registry: currentHost.registry,
                child: SingleChildScrollView(
                  child: ListenableBuilder(
                    listenable: model,
                    builder: (_, _) {
                      final source =
                          model.currentSession!.messageStream.messages.last;
                      return Column(
                        children: [
                          for (final slot in PluginSlotId.values)
                            PluginSlotHost(
                              slot: slot,
                              contextData: {
                                'sourceMessageId': source.id,
                                'sourceSwipeIndex': source.swipeId,
                                'role': source.role.value,
                              },
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
  return _Fixture(currentHost, model, sessions, generation, global, consumed);
}

final class _States extends Fake implements PluginSessionStateRepository {
  @override
  Future<Map<String, String>> read(PluginStateScope scope) async => const {};
}

final class _GlobalVariables extends Fake implements GlobalVariableRepository {
  int reads = 0;

  @override
  Future<VariableSnapshot> load() async {
    reads++;
    return VariableSnapshot(revision: 0, values: const {});
  }
}

/// 插件裸请求只走支持配额端口的仓库；测试替身转发到同一记录列表。
final class _PluginPortGeneration
    implements ChatGenerationRepository, PluginModelGenerationPort {
  _PluginPortGeneration(this._memory);

  final MemoryChatGenerationRepository _memory;

  @override
  ChatGeneration generate({
    required ModelConnection connection,
    required List<ChatMessage> messages,
    SamplingParameters sampling = const SamplingParameters(),
  }) => _memory.generate(
    connection: connection,
    messages: messages,
    sampling: sampling,
  );

  @override
  ChatGeneration generateForPlugin({
    required PluginModelGenerationScope scope,
    required ModelConnection connection,
    required List<ChatMessage> messages,
    SamplingParameters sampling = const SamplingParameters(),
  }) => _memory.generate(
    connection: connection,
    messages: messages,
    sampling: sampling,
  );
}

/// 原生插件写会话变量走受保护写入；按修订号比较后写回内存记录。
final class _GuardedSessions
    implements ChatSessionRepository, ChatSessionGuardedWrite {
  _GuardedSessions(this._memory);

  final MemoryChatSessionRepository _memory;

  @override
  Future<ChatSessionsLoadResult> loadAll() => _memory.loadAll();

  @override
  Future<void> save(ChatSessionSnapshot snapshot) => _memory.save(snapshot);

  @override
  Future<bool> saveGuarded(
    ChatSessionSnapshot snapshot, {
    required int expectedRevision,
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent() ||
        _memory.records[snapshot.id]?.revision != expectedRevision) {
      return false;
    }
    _memory.records[snapshot.id] = snapshot;
    return true;
  }
}
