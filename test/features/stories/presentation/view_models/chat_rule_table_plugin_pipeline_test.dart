// 验证真实发送及预览共享规则、表格和原生插件预算管线，完成提交与失败取消隔离。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/services/token_estimator.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/domain/services/plugin_session_policy_evaluator.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';
import 'package:nyx/features/rules/domain/models/variable_schema.dart';
import 'package:nyx/features/rules/domain/repositories/rule_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_plugin_grant.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/chat_rule_evaluation.dart';
import 'package:nyx/features/stories/presentation/services/chat_native_plugin_host.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/tables/data/repositories/sqlite_table_repository.dart';
import 'package:nyx/features/tables/domain/models/table_batch.dart';
import 'package:nyx/features/tables/domain/models/table_schema.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../tables/in_memory_sqlite_document_store.dart';

const _sessionId = 'session-pipeline';
const _card = CharacterCard(
  id: 'pipeline-character',
  name: '管线角色',
  description:
      '插件变量={{getvar::nativeFlag}}；发送前计数={{getvar::beforeCount}}；'
      '显式空={{getvar::nativeNull}}',
  tags: [],
  openingMessage: '',
);
const _pack = RulePack(
  id: 'pipeline-pack',
  name: '协同规则',
  variableSchema: VariableSchemaSet(id: 'pipeline-variables'),
  rules: [
    RuleDefinition(
      id: 'before',
      name: '发送前',
      trigger: RuleTriggerEvent.beforeSend,
      conditions: [
        RuleCondition(
          path: 'nativeFlag',
          operator: RuleConditionOperator.eq,
          value: '已写入',
        ),
      ],
      actions: [
        RuleAction.incrementVariable(key: 'beforeCount'),
        RuleAction.emitPromptContribution(
          id: 'rule-prompt',
          content: '规则发送前贡献',
          once: true,
        ),
      ],
    ),
    RuleDefinition(
      id: 'complete',
      name: '回复完成',
      trigger: RuleTriggerEvent.afterReply,
      actions: [RuleAction.incrementVariable(key: 'completeCount')],
    ),
  ],
);

void main() {
  test('规则 beforeSend、表格、插件变量和提示进入同一预算，预览只读且与发送一致', () async {
    final f = await _fixture(withHistory: true);
    final before = f.model.currentSession!.snapshot();
    final writes = f.sessions.saveAttempts;
    final request = f.model.capturePromptPreview()!;
    final preview = (await f.model.previewCurrentRequest(request))!;
    expect(preview.budgetExceeded, isFalse);
    expect(preview.droppedHistoryMessages, greaterThan(0));
    expect(preview.requestText, contains('规则发送前贡献'));
    expect(preview.requestText, contains('黄铜钥匙'));
    expect(preview.requestText, contains('原生插件提示'));
    expect(preview.requestText, contains('插件变量=已写入'));
    expect(preview.requestText, contains('发送前计数=1'));
    expect(f.generation.calls, isEmpty);
    expect(f.sessions.saveAttempts, writes);
    expect(f.model.currentSession!.revision, before.revision);
    expect(_ruleState(f), isNull);
    expect(f.model.completedReplySerial, 0);

    expect(f.model.send(f.model.draft), isTrue);
    await _until(() => f.generation.calls.isNotEmpty);
    final call = f.generation.calls.single;
    expect(
      call.messages.map((m) => (m.role, m.content)),
      preview.messages.map((m) => (m.role, m.content)),
    );
    expect(
      estimateRequestTokens(call.messages.map((m) => m.content)),
      preview.estimatedTokens,
    );
    expect(f.model.acceptedTurnSerial, 1);
    expect(_ruleState(f), isNull);
    call.text('成功回复');
    call.finish();
    await _until(() => !f.model.busy);
    await _until(() => f.completions.length == 1);
    expect(_ruleState(f)!['variables'], {'beforeCount': 1, 'completeCount': 1});
    expect(_ruleState(f)!['onceIds'], isNotEmpty);
    expect(f.model.completedReplySerial, 1);
    expect(await f.model.flush(), isTrue);
    final stored = f.sessions.records[_sessionId]!.messageStream;
    expect(stored.chatMetadata[ChatRuleEvaluation.metadataKey], _ruleState(f));
  });

  test('插件变量覆盖持久值且保留显式空，异步装配冻结回调快照', () async {
    final f = await _fixture();
    await f.plugin.variables.write('nativeFlag', '持久旧值');
    await f.plugin.variables.write('nativeNull', '持久旧值');
    final values = <String, Object?>{'nativeFlag': '已写入', 'nativeNull': null};
    f.variableOverrides = values;
    final request = f.model.capturePromptPreview()!;
    final pending = f.model.previewCurrentRequest(request);
    values['nativeFlag'] = '异步迟到值';
    values['nativeNull'] = '异步迟到值';
    final preview = (await pending)!;
    expect(preview.requestText, contains('插件变量=已写入'));
    expect(preview.requestText, contains('规则发送前贡献'));
    expect(preview.requestText, isNot(contains('持久旧值')));
    expect(preview.requestText, isNot(contains('异步迟到值')));
    expect(_ruleState(f), isNull);

    values['nativeFlag'] = '已写入';
    values['nativeNull'] = null;
    expect(f.model.send(f.model.draft), isTrue);
    await _until(() => f.generation.calls.isNotEmpty);
    final call = f.generation.calls.single;
    expect(
      call.messages.map((m) => (m.role, m.content)),
      preview.messages.map((m) => (m.role, m.content)),
    );
    call.text('覆盖变量回复');
    call.finish();
    await _until(() => !f.model.busy);
    expect(_ruleState(f)!['variables'], {'beforeCount': 1, 'completeCount': 1});
    expect(f.model.completedReplySerial, 1);
  });

  test('失败及取消不提交规则状态或 complete，重试成功只提交一次', () async {
    final f = await _fixture();
    expect(f.model.send(f.model.draft), isTrue);
    await _until(() => f.generation.calls.length == 1);
    f.generation.calls.last.text('失败片段');
    f.generation.calls.last.fail(
      const ChatFailure(ChatFailureKind.authentication),
    );
    await _until(() => !f.model.busy);
    expect(_ruleState(f), isNull);
    expect(f.model.completedReplySerial, 0);
    expect(f.completions, isEmpty);

    final retry = f.model.capturePromptPreview()!;
    final preview = (await f.model.previewCurrentRequest(retry))!;
    expect(preview.isRetry, isTrue);
    expect(f.model.retryLast(), isTrue);
    await _until(() => f.generation.calls.length == 2);
    final cancelled = f.generation.calls.last;
    expect(
      cancelled.messages.map((m) => (m.role, m.content)),
      preview.messages.map((m) => (m.role, m.content)),
    );
    cancelled.text('取消片段');
    await _until(() => f.model.turns.last.assistantText == '取消片段');
    f.model.stop();
    cancelled.text('迟到正文');
    cancelled.finish();
    await Future<void>.delayed(Duration.zero);
    expect(_ruleState(f), isNull);
    expect(f.model.completedReplySerial, 0);
    expect(f.completions, isEmpty);
    expect(f.model.turns.last.assistantText, '取消片段');
    expect(f.model.draft, '检查背包');

    expect(f.model.retryLast(), isTrue);
    await _until(() => f.generation.calls.length == 3);
    expect(
      f.generation.calls.last.messages.map((m) => m.content).join('\n'),
      contains('原生插件提示'),
    );
    f.generation.calls.last.text('成功重试');
    f.generation.calls.last.finish();
    await _until(() => !f.model.busy);
    await _until(() => f.completions.length == 1);
    expect(f.model.turns, hasLength(1));
    expect(_ruleState(f)!['variables'], {'beforeCount': 1, 'completeCount': 1});
    expect(f.model.completedReplySerial, 1);
  });

  test('续写保留前缀与草稿，使用插件提示和变量并在完成后提交', () async {
    final f = await _fixture();
    expect(f.model.send(f.model.draft), isTrue);
    await _until(() => f.generation.calls.isNotEmpty);
    f.generation.calls.single.text('未完前缀');
    f.generation.calls.single.finish(ChatFinishReason.length);
    await _until(() => !f.model.busy);
    expect(_ruleState(f), isNull);
    f.model.setDraft('下一条草稿');
    expect(f.model.continueLast(), isTrue);
    await _until(() => f.generation.calls.length == 2);
    final continuation = f.generation.calls.last;
    expect(continuation.messages.last.content, '未完前缀');
    final prompt = continuation.messages.map((m) => m.content).join('\n');
    expect(prompt, contains('原生插件提示'));
    expect(prompt, contains('插件变量=已写入'));
    expect(prompt, contains('规则发送前贡献'));
    expect(prompt, contains('黄铜钥匙'));
    continuation.text('接上后文');
    continuation.finish();
    await _until(() => !f.model.busy);
    expect(f.model.turns.single.assistantText, '未完前缀接上后文');
    expect(f.model.draft, '下一条草稿');
    expect(_ruleState(f)!['variables'], {'beforeCount': 1, 'completeCount': 1});
    expect(f.model.completedReplySerial, 1);
  });

  test('插件必需提示超限时预览与发送均拒绝，且不接收回合或完成提交', () async {
    final f = await _fixture();
    await f.plugin.prompt.set('huge', '插件提示' * 3000);
    final request = f.model.capturePromptPreview()!;
    final preview = (await f.model.previewCurrentRequest(request))!;
    expect(preview.budgetExceeded, isTrue);
    expect(f.model.send(f.model.draft), isTrue);
    await _until(() => !f.model.busy);
    expect(f.generation.calls, isEmpty);
    expect(f.model.failure, ChatFailureKind.requestTooLarge);
    expect(f.model.turns, isEmpty);
    expect(f.model.draft, '检查背包');
    expect(_ruleState(f), isNull);
    expect(f.model.acceptedTurnSerial, 0);
    expect(f.model.completedReplySerial, 0);
  });

  for (final cleanup in ['路由失活', '宿主销毁']) {
    test('$cleanup 后预览和生成排除旧宿主贡献，持久变量仍属于会话', () async {
      final f = await _fixture();
      if (cleanup == '路由失活') {
        f.hostCurrent = false;
      } else {
        f.host.dispose();
      }
      expect(f.host.isCurrent, isFalse);
      expect(await f.host.activePromptContributions(), isEmpty);
      expect(f.host.activeVariables(), isEmpty);
      await expectLater(
        f.plugin.prompt.set('late', '迟到提示'),
        throwsA(isA<PluginStateException>()),
      );
      final request = f.model.capturePromptPreview()!;
      final preview = (await f.model.previewCurrentRequest(request))!;
      expect(preview.requestText, isNot(contains('原生插件提示')));
      // 宿主租约失效不会删除已持久化的会话变量，也不阻止独立的原生聊天。
      expect(preview.requestText, contains('插件变量=已写入'));
      expect(f.model.send(f.model.draft), isTrue);
      await _until(() => f.generation.calls.isNotEmpty);
      final chat = f.generation.calls.single;
      expect(
        chat.messages.map((m) => (m.role, m.content)),
        preview.messages.map((m) => (m.role, m.content)),
      );
      chat.text('原生聊天结果');
      chat.finish();
      await _until(() => !f.model.busy);
      expect(_ruleState(f)!['variables'], {
        'beforeCount': 1,
        'completeCount': 1,
      });
      expect(f.model.completedReplySerial, 1);
      expect(f.completions, isEmpty);

      // 单独授权的插件生成仍可使用会话变量，但不能复活旧宿主或提交聊天回合。
      final ruleState = _ruleState(f);
      final turns = f.model.turns.length;
      final token = f.model.captureSettings()!;
      final grant = ChatPluginGrant(
        id: 'isolated-generation',
        digest: 'd' * 64,
        capabilities: const {'chat.generate'},
      );
      expect(await f.model.setPluginGrants(token, [grant]), isTrue);
      // 生成入口要求调用方持有本次请求的插件授权租约，测试显式签发并放行确认。
      final authorization = await const PluginSessionPolicyEvaluator()
          .authorizeGeneration(
            scope: PluginStateScope(
              sessionId: f.model.currentSession!.id,
              pluginId: grant.id,
              digest: grant.digest,
            ),
            readPolicy: () => f.model.pluginGenerationPolicy,
            isCurrent: () => true,
            confirm: () async => true,
          );
      final operation = f.model.startPluginGeneration(
        authorization: authorization,
        token: token,
        grant: grant,
        expectedRevision: f.model.currentSession!.revision,
        input: '独立推演',
        isRendererCurrent: () => true,
      )!;
      await _until(() => f.generation.calls.length == 2);
      final call = f.generation.calls.last;
      final prompt = call.messages.map((m) => m.content).join('\n');
      expect(prompt, isNot(contains('原生插件提示')));
      expect(prompt, contains('插件变量=已写入'));
      call.text('独立生成结果');
      call.finish();
      expect(await operation.result, '独立生成结果');
      expect(_ruleState(f), ruleState);
      expect(f.model.turns, hasLength(turns));
      expect(f.model.completedReplySerial, 1);
      expect(f.completions, isEmpty);
    });
  }
}

Map<String, Object?>? _ruleState(_Fixture f) {
  final stream = f.model.currentSession!.messageStream;
  return stream.chatMetadata[ChatRuleEvaluation.metadataKey]
      as Map<String, Object?>?;
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(condition(), isTrue, reason: '等待真实管线进入目标状态');
}

final class _Fixture {
  late final ChatViewModel model;
  late final ChatNativePluginHost host;
  late final NyxPluginHostContext plugin;
  final sessions = MemoryChatSessionRepository();
  final generation = MemoryChatGenerationRepository();
  final completions = <Object>[];
  bool hostCurrent = true;
  Map<String, Object?>? variableOverrides;
}

Future<_Fixture> _fixture({bool withHistory = false}) async {
  final f = _Fixture();
  final store = InMemorySqliteDocumentStore(now: () => DateTime.utc(2026));
  final tables = SqliteTableRepository(store: store);
  f.sessions.records[_sessionId] = ChatSessionSnapshot(
    id: _sessionId,
    character: _card,
    opening: '',
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    revision: 1,
    draft: '检查背包',
    turns: [
      if (withHistory)
        for (var i = 0; i < 3; i++)
          ChatTurn(
            id: 'history-$i',
            userText: 'old question ' * 300,
            assistantText: 'old answer ' * 300,
            status: ChatTurnStatus.complete,
          ),
    ],
  );
  await tables.createTable(
    _sessionId,
    TableSchema(
      id: 'inventory',
      name: '背包',
      columns: const [
        TableColumn(id: 'name', name: '名称', type: TableColumnType.text),
      ],
    ),
  );
  await tables.applyBatch(_sessionId, 'inventory', [
    TableBatchOp.insertRow(rowId: 'key', cells: const {'name': '黄铜钥匙'}),
  ], expectedRevision: 1);
  f.model = ChatViewModel(
    connections: _Connections(),
    generation: f.generation,
    sessions: f.sessions,
    tables: tables,
    rules: _Rules(),
    nativePluginPrompts: () => f.host.activePromptContributions(),
    nativePluginVariables: () =>
        f.variableOverrides ?? f.host.activeVariables(),
  );
  await f.model.ready;
  f.model.openSession(_sessionId);
  const permissions = {
    'prompt.write',
    'variables.write',
    'variables.read',
    'events.subscribe',
  };
  f.host = ChatNativePluginHost(
    model: f.model,
    sessionId: _sessionId,
    states: _States(),
    tables: () => tables,
    context: () => throw StateError('此测试不打开 UI'),
    isCurrent: () => f.hostCurrent,
    includeTableTracker: false,
    plugins: [
      ChatNativePluginRegistration(
        release: NyxPluginRelease(
          manifest: PluginManifestV2(
            id: 'pipeline-plugin',
            name: '协同插件',
            version: '1.0.0',
            minAppVersion: '1.0.0',
            contributions: PluginContributionManifest(permissions: permissions),
          ),
          digest: 'c' * 64,
          grantedPermissions: permissions,
        ),
        start: (_, context) {
          f.plugin = context;
        },
      ),
    ],
  );
  await f.host.start();
  final subscription = f.plugin.events
      .subscribe('chat.reply.completed')
      .listen(f.completions.add);
  await f.plugin.variables.write('nativeFlag', '已写入');
  await f.plugin.prompt.set('instruction', '原生插件提示');
  addTearDown(() async {
    await subscription.cancel();
    f.host.dispose();
    f.model.dispose();
    await f.model.flush();
    await f.generation.dispose();
    await tables.dispose();
    await store.close();
  });
  return f;
}

final class _Connections extends Fake implements ModelContextBudgetReader {
  final delegate = MemoryModelConnectionRepository()
    ..connection = const ModelConnection(
      baseUrl: 'https://example.invalid/v1',
      apiKey: 'synthetic',
      modelId: 'pipeline-model',
    );

  @override
  Future<ModelConfiguration> loadConfiguration() async =>
      delegate.configuration.withContextTokens(1700);

  @override
  Future<int?> loadContextTokens() async => 1700;
}

final class _Rules extends Fake implements RuleRepository {
  @override
  Future<StoredRulePack?> loadPack(String sessionId) async =>
      const StoredRulePack(pack: _pack, revision: 1);
}

final class _States extends Fake implements PluginSessionStateRepository {
  @override
  Future<Map<String, String>> read(PluginStateScope scope) async => const {};
}
