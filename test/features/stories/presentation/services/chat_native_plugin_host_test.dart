// 验证聊天原生插件的槽位激活、表格审批与会话租约撤销。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/domain/services/sample_table_tracker_plugin.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';
import 'package:nyx/features/stories/presentation/services/chat_native_plugin_host.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/tables/data/repositories/sqlite_table_repository.dart';
import 'package:nyx/features/tables/domain/models/table_batch.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';
import 'package:nyx/features/tables/domain/models/table_schema.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../tables/in_memory_sqlite_document_store.dart';

const _firstSession = 'session-plugin-first';
const _secondSession = 'session-plugin-second';
const _tableId = SampleTableTrackerPlugin.defaultTable;
const _sourceMessageId = 'msg-turn-1-assistant';
const _sourceCandidateId = 'candidate-msg-turn-1-assistant-0';
const _sourceText = '合成回复';
const _source = {
  'sourceMessageId': _sourceMessageId,
  'sourceSwipeIndex': 0,
  'sourceCandidateId': _sourceCandidateId,
  'rawText': _sourceText,
};
const _cells = {'name': '黄铜钥匙'};

final _stale = isA<PluginStateException>().having(
  (error) => error.issue,
  'issue',
  PluginStateIssue.stale,
);

void main() {
  testWidgets('插件提示与显式空变量进入预览，撤销后快照失效且清空贡献', (tester) async {
    final fixture = await _mountHost(tester);
    await fixture.host.start();
    final plugin = fixture.plugin();
    await plugin.variables.write('nativeName', '插件变量');
    await plugin.variables.write('nativeNull', null);
    expect(await plugin.variables.read('nativeName'), '插件变量');
    expect(await plugin.variables.read('nativeNull'), isNull);
    expect(fixture.host.activeVariables(), isEmpty);
    expect(
      fixture.sessions.records[_firstSession]!.messageStream.chatVariables,
      containsPair('nativeName', '插件变量'),
    );
    expect(
      fixture.sessions.records[_firstSession]!.messageStream.chatVariables,
      containsPair('nativeNull', null),
    );
    await plugin.prompt.set('instruction', '原生插件提示');
    expect(await plugin.prompt.read('instruction'), '原生插件提示');
    final request = fixture.model.capturePromptPreview()!;
    final preview = await fixture.model.previewCurrentRequest(request);
    expect(preview!.requestText, contains('原生插件提示'));
    final pendingRequest = fixture.model.capturePromptPreview()!;
    final pendingPreview = fixture.model.previewCurrentRequest(pendingRequest);
    await plugin.prompt.set('instruction', '更新插件提示');
    expect(fixture.model.isPromptPreviewCurrent(request), isFalse);
    expect(await fixture.model.previewCurrentRequest(request), isNull);
    expect(await pendingPreview, isNull);
    final current = fixture.model.capturePromptPreview()!;
    expect(
      (await fixture.model.previewCurrentRequest(current))!.requestText,
      contains('更新插件提示'),
    );
    await plugin.prompt.set('instruction', null);
    expect(await fixture.host.activePromptContributions(), isEmpty);
    await plugin.prompt.set('instruction', '待撤销片段');
    final beforeDispose = fixture.model.capturePromptPreview()!;
    fixture.host.dispose();
    await plugin.revoked;
    expect(fixture.model.isPromptPreviewCurrent(beforeDispose), isFalse);
    expect(await fixture.host.activePromptContributions(), isEmpty);
    expect(fixture.host.activeVariables(), isEmpty);
    await expectLater(plugin.prompt.set('late', '迟到'), throwsA(_stale));
    expect(fixture.model.completedReplySerial, 0);
    expect(fixture.sessions.records[_secondSession]!.draft, '第二会话草稿');
  });

  testWidgets('宿主启动后显式注入的表格跟踪插件出现在已挂载槽位', (tester) async {
    final fixture = await _mountHost(tester);
    expect(find.text('表格 · 0'), findsNothing);
    expect(find.text('原生表格跟踪设置'), findsNothing);

    await fixture.host.start();
    await tester.pumpAndSettle();

    expect(
      fixture.host.registry.activePluginIds,
      contains(SampleTableTrackerPlugin.id),
    );
    expect(find.widgetWithText(NyxOptionChip, '表格 · 0'), findsOneWidget);
    expect(find.text('提取表格'), findsOneWidget);
    expect(find.text('解析消息表格'), findsOneWidget);
    expect(find.widgetWithText(ListTile, '原生表格跟踪设置'), findsOneWidget);
  });

  testWidgets('插件写入聊天草稿并读取快照，批准后才提交表格', (tester) async {
    final fixture = await _mountHost(tester);
    await fixture.host.start();
    final plugin = fixture.plugin();

    await plugin.chat.setDraft('检查背包');
    expect(fixture.model.draft, '检查背包');
    expect(await fixture.model.flush(), isTrue);
    expect(fixture.sessions.records[_firstSession]!.draft, '检查背包');

    final snapshot = (await plugin.tables.snapshot(_tableId))!;
    expect(snapshot.sessionId, _firstSession);
    expect(snapshot.tableId, _tableId);
    expect(snapshot.rows, isEmpty);
    final writesBeforeReview = fixture.store.writeAttempts;

    final review = plugin.tables.review(
      _draftFor(snapshot, fixture.model.currentSession!.revision),
    );
    await tester.pumpAndSettle();
    expect(find.text('审阅提取 · 背包'), findsOneWidget);
    expect(find.text('名称：黄铜钥匙'), findsOneWidget);
    expect(fixture.store.writeAttempts, writesBeforeReview);
    expect(
      (await fixture.tables.getTable(_firstSession, _tableId))!.rows,
      isEmpty,
    );

    await tester.tap(find.widgetWithText(FilledButton, '批准并提交'));
    await tester.pumpAndSettle();

    final saved = (await review)!;
    final row = saved.rows.single;
    expect(saved.revision, snapshot.revision + 1);
    expect(row.cells, _cells);
    expect(row.sourceMessageId, _source['sourceMessageId']);
    expect(row.sourceSwipeIndex, _source['sourceSwipeIndex']);
    expect(fixture.store.writeAttempts, writesBeforeReview + 1);
    final reloaded = (await plugin.tables.snapshot(_tableId))!;
    expect(reloaded.revision, saved.revision);
    expect(reloaded.rows.single.rowId, row.rowId);
    expect(reloaded.rows.single.cells, _cells);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.widgetWithText(NyxOptionChip, '表格 · 1'), findsOneWidget);
    expect(find.text('1 条表格记录'), findsOneWidget);
  });

  testWidgets('切换会话后拒绝旧插件迟到的草稿写入', (tester) async {
    final fixture = await _mountHost(tester);
    await fixture.host.start();
    final plugin = fixture.plugin();
    final result = Completer<String>();
    final rejected = expectLater(
      result.future.then(plugin.chat.setDraft),
      throwsA(_stale),
    );

    fixture.model.openSession(_secondSession);
    expect(fixture.model.sessionId, _secondSession);
    expect(fixture.host.isCurrent, isFalse);
    // 先让旧插件回写，验证宿主的会话检查在页面清理前就已生效。
    result.complete('第一会话的迟到结果');
    await rejected;
    expect(fixture.model.draft, '第二会话草稿');
    expect(await fixture.model.flush(), isTrue);
    expect(fixture.sessions.records[_firstSession]!.draft, '第一会话草稿');
    expect(fixture.sessions.records[_secondSession]!.draft, '第二会话草稿');

    // 真实聊天页在替换会话宿主时调用 dispose，撤销旧运行时租约。
    fixture.host.dispose();
    await plugin.revoked;
    await tester.pumpAndSettle();
    expect(find.text('原生表格跟踪设置'), findsNothing);
  });

  testWidgets('销毁宿主撤销租约与待审阅对话框，旧插件无法提交', (tester) async {
    final fixture = await _mountHost(tester);
    await fixture.host.start();
    final plugin = fixture.plugin();
    final snapshot = (await plugin.tables.snapshot(_tableId))!;
    final writesBeforeReview = fixture.store.writeAttempts;
    final reviewRejected = expectLater(
      plugin.tables.review(
        _draftFor(snapshot, fixture.model.currentSession!.revision),
      ),
      throwsA(_stale),
    );
    await tester.pumpAndSettle();
    expect(find.text('审阅提取 · 背包'), findsOneWidget);

    fixture.host.dispose();
    await tester.pumpAndSettle();
    await plugin.revoked;
    await reviewRejected;

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('表格 · 0'), findsNothing);
    await expectLater(plugin.chat.setDraft('销毁后的结果'), throwsA(_stale));
    expect(fixture.model.draft, '第一会话草稿');
    expect(fixture.store.writeAttempts, writesBeforeReview);
    expect(
      (await fixture.tables.getTable(_firstSession, _tableId))!.revision,
      snapshot.revision,
    );
  });
}

TableExtractionDraft _draftFor(TableDocument snapshot, int sessionRevision) =>
    TableExtractionDraft(
      id: 'review-one',
      sessionId: snapshot.sessionId,
      tableId: snapshot.tableId,
      expectedRevision: snapshot.revision,
      sourceMessageId: _sourceMessageId,
      sourceSwipeIndex: _source['sourceSwipeIndex'] as int,
      sourceCandidateValue: _sourceText,
      sourceCandidateId: _sourceCandidateId,
      sourceSessionRevision: sessionRevision,
      operations: [TableBatchOp.insertRow(cells: _cells)],
    );

Future<
  ({
    ChatNativePluginHost host,
    ChatViewModel model,
    MemoryChatSessionRepository sessions,
    InMemorySqliteDocumentStore store,
    SqliteTableRepository tables,
    NyxPluginHostContext Function() plugin,
  })
>
_mountHost(WidgetTester tester) async {
  final sessions = MemoryChatSessionRepository();
  sessions.records[_firstSession] = storageSnapshot(
    id: _firstSession,
    draft: '第一会话草稿',
  );
  sessions.records[_secondSession] = storageSnapshot(
    id: _secondSession,
    draft: '第二会话草稿',
  );
  final generation = MemoryChatGenerationRepository();
  late final ChatNativePluginHost host;
  final model = ChatViewModel(
    connections: MemoryModelConnectionRepository(),
    generation: generation,
    sessions: sessions,
    nativePluginPrompts: () => host.activePromptContributions(),
    nativePluginVariables: () => host.activeVariables(),
  );
  final store = InMemorySqliteDocumentStore(
    now: () => DateTime.utc(2026, 1, 1),
  );
  final tables = SqliteTableRepository(store: store);
  addTearDown(() {
    model.dispose();
    unawaited(generation.dispose());
    unawaited(tables.dispose());
    unawaited(store.close());
  });
  await model.ready;
  model.openSession(_firstSession);
  await tables.createTable(
    _firstSession,
    TableSchema(
      id: _tableId,
      name: '背包',
      columns: const [
        TableColumn(id: 'name', name: '名称', type: TableColumnType.text),
      ],
    ),
  );

  late BuildContext context;
  late NyxPluginHostContext plugin;
  const permissions = {
    'chat.write',
    'tables.read',
    'tables.write',
    'variables.read',
    'variables.write',
    'prompt.read',
    'prompt.write',
  };
  final trackerManifest = SampleTableTrackerPlugin.manifest();
  host = ChatNativePluginHost(
    model: model,
    sessionId: _firstSession,
    states: _EmptyPluginStates(),
    tables: () => tables,
    context: () => context,
    isCurrent: () => context.mounted,
    plugins: [
      ChatNativePluginRegistration(
        release: NyxPluginRelease(
          manifest: trackerManifest,
          digest: 'b' * 64,
          grantedPermissions: trackerManifest.contributions.permissions,
        ),
        start: SampleTableTrackerPlugin.start,
      ),
      ChatNativePluginRegistration(
        release: NyxPluginRelease(
          manifest: PluginManifestV2(
            id: 'test-chat-writer',
            name: '测试写入插件',
            version: '1.0.0',
            minAppVersion: '1.0.0',
            contributions: PluginContributionManifest(permissions: permissions),
          ),
          digest: 'a' * 64,
          grantedPermissions: permissions,
        ),
        start: (_, value) {
          plugin = value;
        },
      ),
    ],
  );
  addTearDown(host.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (current) {
          context = current;
          return Scaffold(
            body: PluginSlotScope(
              registry: host.registry,
              child: const Column(
                children: [
                  PluginSlotHost(slot: PluginSlotId.composerToolbar),
                  PluginSlotHost(slot: PluginSlotId.pluginSettings),
                  PluginSlotHost(
                    slot: PluginSlotId.messageActionMenu,
                    contextData: _source,
                  ),
                  PluginSlotHost(
                    slot: PluginSlotId.messageAfterContent,
                    contextData: _source,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
  return (
    host: host,
    model: model,
    sessions: sessions,
    store: store,
    tables: tables,
    plugin: () => plugin,
  );
}

final class _EmptyPluginStates extends Fake
    implements PluginSessionStateRepository {
  @override
  Future<Map<String, String>> read(PluginStateScope scope) async => const {};
}
