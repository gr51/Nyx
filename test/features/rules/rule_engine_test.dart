// 验证变量模式默认值/钳制/派生计算、6类事件规则求值、提示词贡献排序与预算、版本迁移回滚、静态草稿检测及 SQLite CAS 持久化。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/features/mvu_plugin/domain/mvu_rule_import_interpreter.dart';
import 'package:nyx/features/rules/data/repositories/sqlite_rule_repository.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';
import 'package:nyx/features/rules/domain/models/rule_prompt_contribution.dart';
import 'package:nyx/features/rules/domain/models/variable_schema.dart';
import 'package:nyx/features/rules/domain/repositories/rule_repository.dart';
import 'package:nyx/features/rules/domain/services/rule_engine.dart';
import 'package:nyx/features/rules/domain/services/rule_import_detector.dart';
import 'package:nyx/features/rules/domain/services/rule_migration.dart';

final class _FakeSqliteDocumentStore implements SqliteNamespaceStore {
  final Map<String, Map<String, SqliteRecord>> _tables = {};

  @override
  Future<SqliteRecord?> read(String namespace, String key) async {
    checkSqliteNamespace(namespace);
    checkSqliteKey(key);
    return _tables[namespace]?[key];
  }

  @override
  Future<List<SqliteRecord>> list(String namespace, {int limit = 100}) async {
    checkSqliteNamespace(namespace);
    final entries = _tables[namespace]?.values.toList() ?? const [];
    return entries.take(limit).toList();
  }

  @override
  Future<int> write({
    required String namespace,
    required String key,
    required Map<String, Object?> document,
    int? expectedRevision,
  }) async {
    checkSqliteNamespace(namespace);
    checkSqliteKey(key);
    checkSqliteDocument(document);
    final table = _tables.putIfAbsent(namespace, () => {});
    final existing = table[key];
    if (expectedRevision == null) {
      if (existing != null) {
        throw const SqliteStoreException(
          SqliteStoreIssue.conflict,
          'Record already exists',
        );
      }
      table[key] = SqliteRecord(
        namespace: namespace,
        key: key,
        document: Map<String, Object?>.from(document),
        revision: 1,
        updatedAt: DateTime.now(),
      );
      return 1;
    }
    if (existing == null || existing.revision != expectedRevision) {
      throw const SqliteStoreException(
        SqliteStoreIssue.conflict,
        'Revision mismatch',
      );
    }
    final nextRev = existing.revision + 1;
    table[key] = SqliteRecord(
      namespace: namespace,
      key: key,
      document: Map<String, Object?>.from(document),
      revision: nextRev,
      updatedAt: DateTime.now(),
    );
    return nextRev;
  }

  @override
  Future<void> delete({
    required String namespace,
    required String key,
    required int expectedRevision,
  }) async {
    final table = _tables[namespace];
    final existing = table?[key];
    if (existing == null || existing.revision != expectedRevision) {
      throw const SqliteStoreException(
        SqliteStoreIssue.conflict,
        'Revision mismatch',
      );
    }
    table!.remove(key);
  }

  @override
  Future<List<String>> namespaces() async => _tables.keys.toList();

  @override
  Future<List<SqliteRecord>> readNamespace(String namespace) async {
    checkSqliteNamespace(namespace);
    final records = _tables[namespace]?.values.toList() ?? <SqliteRecord>[];
    return records..sort((a, b) => a.key.compareTo(b.key));
  }

  @override
  Future<void> replaceNamespace(
    String namespace,
    List<SqliteRecord> records, {
    required List<SqliteRecord> expectedRecords,
  }) async {
    checkSqliteNamespace(namespace);
    final current = _tables[namespace] ?? const <String, SqliteRecord>{};
    if (current.length != expectedRecords.length ||
        expectedRecords.any(
          (expected) => current[expected.key]?.revision != expected.revision,
        )) {
      throw const SqliteStoreException(
        SqliteStoreIssue.conflict,
        'Snapshot mismatch',
      );
    }
    _tables[namespace] = {for (final record in records) record.key: record};
  }

  @override
  Future<void> close() async {}
}

void main() {
  group('VariableSchemaSet', () {
    test('applies defaults, clamps bounds, and computes derived fields', () {
      const schema = VariableSchemaSet(
        id: 'combat_schema',
        fields: [
          VariableFieldSchema(
            key: 'hp',
            label: '生命值',
            type: VariableValueType.number,
            defaultValue: 100,
            minValue: 0,
            maxValue: 100,
          ),
          VariableFieldSchema(
            key: 'maxHp',
            label: '最大生命值',
            type: VariableValueType.number,
            defaultValue: 100,
            minValue: 1,
          ),
          VariableFieldSchema(
            key: 'hpRatio',
            label: '生命比例',
            type: VariableValueType.number,
            derivedExpression: 'hp / maxHp',
            readOnly: true,
          ),
          VariableFieldSchema(
            key: 'statusLabel',
            label: '状态标签',
            type: VariableValueType.string,
            derivedExpression: "concat('HP:', clamp(hp, 0, 100))",
            readOnly: true,
          ),
          VariableFieldSchema(
            key: 'tags',
            label: '标签',
            type: VariableValueType.list,
            defaultValue: ['normal'],
          ),
        ],
      );

      final result = schema.applyDefaultsAndClamp({'hp': 150});
      expect(result['hp'], 100);
      expect(result['maxHp'], 100);
      expect(result['hpRatio'], 1.0);
      expect(result['statusLabel'], 'HP:100');
      expect(result['tags'], ['normal']);
    });
  });

  group('RuleEngine', () {
    const engine = RuleEngine();

    test('evaluates all 6 trigger events with conditions and actions', () {
      final pack = RulePack(
        id: 'rpg',
        name: 'RPG Rules',
        variableSchema: const VariableSchemaSet(
          id: 'rpg_schema',
          fields: [
            VariableFieldSchema(
              key: 'hp',
              label: 'HP',
              type: VariableValueType.number,
              defaultValue: 50,
              minValue: 0,
              maxValue: 100,
            ),
            VariableFieldSchema(
              key: 'combo',
              label: 'Combo',
              type: VariableValueType.number,
              defaultValue: 0,
            ),
            VariableFieldSchema(
              key: 'flag',
              label: 'Flag',
              type: VariableValueType.boolean,
              defaultValue: false,
            ),
          ],
        ),
        rules: const [
          RuleDefinition(
            id: 'r_before',
            name: 'Before send attack',
            trigger: RuleTriggerEvent.beforeSend,
            conditions: [
              RuleCondition(
                path: 'messageText',
                operator: RuleConditionOperator.contains,
                value: 'attack',
              ),
            ],
            actions: [
              RuleAction.incrementVariable(key: 'combo', delta: 2),
              RuleAction.emitNotice(message: 'Attack detected'),
            ],
          ),
          RuleDefinition(
            id: 'r_after',
            name: 'After reply heal',
            trigger: RuleTriggerEvent.afterReply,
            conditions: [
              RuleCondition(
                path: 'hp',
                operator: RuleConditionOperator.lt,
                value: 80,
              ),
            ],
            actions: [
              RuleAction.incrementVariable(key: 'hp', delta: 60),
              RuleAction.requestGeneration(
                prompt: 'Summarize battle',
                mode: RuleGenerationMode.raw,
              ),
            ],
          ),
          RuleDefinition(
            id: 'r_edited',
            name: 'Message edited',
            trigger: RuleTriggerEvent.messageEdited,
            actions: [RuleAction.setVariable(key: 'flag', value: true)],
          ),
          RuleDefinition(
            id: 'r_deleted',
            name: 'Message deleted',
            trigger: RuleTriggerEvent.messageDeleted,
            actions: [RuleAction.setVariable(key: 'combo', value: 0)],
          ),
          RuleDefinition(
            id: 'r_swipe',
            name: 'Swipe changed',
            trigger: RuleTriggerEvent.swipeChanged,
            conditions: [
              RuleCondition(
                path: 'swipeIndex',
                operator: RuleConditionOperator.gte,
                value: 1,
              ),
            ],
            actions: [RuleAction.emitNotice(message: 'Swiped')],
          ),
          RuleDefinition(
            id: 'r_var',
            name: 'Variable changed',
            trigger: RuleTriggerEvent.variableChanged,
            conditions: [
              RuleCondition(
                path: 'payload.key',
                operator: RuleConditionOperator.eq,
                value: 'hp',
              ),
            ],
            actions: [
              RuleAction.clampVariable(key: 'hp', minValue: 10, maxValue: 90),
            ],
          ),
        ],
      );

      final r1 = engine.evaluate(
        pack: pack,
        event: RuleTriggerEvent.beforeSend,
        context: const RuleExecutionContext(messageText: 'I attack the slime'),
      );
      expect(r1.variables['combo'], 2);
      expect(r1.notices, ['Attack detected']);

      final r2 = engine.evaluate(
        pack: pack,
        event: RuleTriggerEvent.afterReply,
        context: const RuleExecutionContext(variables: {'hp': 50}),
      );
      expect(r2.variables['hp'], 100);
      expect(r2.generationRequests.single.mode, RuleGenerationMode.raw);

      final r3 = engine.evaluate(
        pack: pack,
        event: RuleTriggerEvent.messageEdited,
        context: const RuleExecutionContext(),
      );
      expect(r3.variables['flag'], true);

      final r4 = engine.evaluate(
        pack: pack,
        event: RuleTriggerEvent.messageDeleted,
        context: const RuleExecutionContext(variables: {'combo': 5}),
      );
      expect(r4.variables['combo'], 0);

      final r5 = engine.evaluate(
        pack: pack,
        event: RuleTriggerEvent.swipeChanged,
        context: const RuleExecutionContext(swipeIndex: 2),
      );
      expect(r5.notices, ['Swiped']);

      final r6 = engine.evaluate(
        pack: pack,
        event: RuleTriggerEvent.variableChanged,
        context: const RuleExecutionContext(
          variables: {'hp': 99},
          eventPayload: {'key': 'hp'},
        ),
      );
      expect(r6.variables['hp'], 90);
    });

    test('orders prompt contributions by position/depth/order and enforces budget + once', () {
      const pack = RulePack(
        id: 'prompt_pack',
        name: 'Prompt Pack',
        variableSchema: VariableSchemaSet(id: 's'),
        rules: [
          RuleDefinition(
            id: 'r1',
            name: 'Depth 2',
            trigger: RuleTriggerEvent.beforeSend,
            actions: [
              RuleAction.emitPromptContribution(
                id: 'c_depth2',
                content: 'AAAABBBB',
                position: RulePromptPosition.atDepth,
                depth: 2,
                order: 10,
              ),
              RuleAction.emitPromptContribution(
                id: 'c_before',
                content: '1234',
                position: RulePromptPosition.beforeSystem,
                order: 5,
                once: true,
              ),
              RuleAction.emitPromptContribution(
                id: 'c_depth1',
                content: 'CCCCDDDD',
                position: RulePromptPosition.atDepth,
                depth: 1,
                order: 20,
              ),
            ],
          ),
        ],
      );

      final res = engine.evaluate(
        pack: pack,
        event: RuleTriggerEvent.beforeSend,
        context: const RuleExecutionContext(totalPromptBudget: 3),
      );

      expect(res.promptContributions.map((c) => c.id).toList(), [
        'c_before',
        'c_depth1',
      ]);
      expect(res.newlyEmittedOnceIds, {'c_before'});

      // 二次执行传入 emittedOnceIds 后，once 条目不再重复注入。
      final res2 = engine.evaluate(
        pack: pack,
        event: RuleTriggerEvent.beforeSend,
        context: RuleExecutionContext(
          totalPromptBudget: 10,
          emittedOnceIds: res.newlyEmittedOnceIds,
        ),
      );
      expect(
        res2.promptContributions.any((c) => c.id == 'c_before'),
        isFalse,
      );
    });
  });

  group('RuleMigrator', () {
    const migrator = RuleMigrator();

    test('migrates step-by-step and rolls back automatically on validation failure', () {
      const pack = RulePack(
        id: 'mig_pack',
        name: 'Mig Pack',
        version: 1,
        variableSchema: VariableSchemaSet(
          id: 's',
          version: 1,
          fields: [
            VariableFieldSchema(
              key: 'health',
              label: 'Health',
              type: VariableValueType.number,
              defaultValue: 50,
            ),
          ],
        ),
        migrations: [
          RuleMigrationStep(
            fromVersion: 1,
            toVersion: 2,
            renameKeys: {'health': 'hp'},
            addDefaults: {'mp': 30},
          ),
        ],
      );

      final ok = migrator.migrate(
        pack: pack,
        variables: {'health': 80},
        targetVersion: 2,
      );
      expect(ok.succeeded, isTrue);
      expect(ok.rolledBack, isFalse);
      expect(ok.pack.version, 2);
      expect(ok.variables['hp'], 80);
      expect(ok.variables['mp'], 30);
      expect(ok.variables.containsKey('health'), isFalse);

      // 校验失败时自动回滚到 v1 快照。
      final failed = migrator.migrate(
        pack: pack,
        variables: {'health': 80},
        targetVersion: 2,
        validator: (_, vars) =>
            (vars['hp'] as num) < 100 ? 'HP too low for v2' : null,
      );
      expect(failed.succeeded, isFalse);
      expect(failed.rolledBack, isTrue);
      expect(failed.pack.version, 1);
      expect(failed.variables['health'], 80);
      expect(failed.variables.containsKey('hp'), isFalse);
    });
  });

  group('RuleImportDetector', () {
    const detector = RuleImportDetector();

    // MVU 的初始变量与 _.set 由第一方插件解释；核心只合并插件给出的声明。
    setUp(() {
      RuleImportInterpreters.instance.register(
        'test-mvu',
        const MvuUpdateVariableInterpreter(),
      );
    });
    tearDown(() => RuleImportInterpreters.instance.unregister('test-mvu'));

    test('extracts [initvar], _.set, and warns on non-translatable JS without execution', () {
      const sample = '''
[initvar]
{"hp": 100, "affection": 10, "mood": "calm"}
[/initvar]
<script>
_.set(stat_data, 'hp', 85);
fetch('https://example.com/hack');
eval('1+1');
</script>
''';

      final result = detector.detectFromText(sample);
      expect(
        result.draftPack.variableSchema.fieldByKey('hp')?.type,
        VariableValueType.number,
      );
      expect(
        result.draftPack.variableSchema.fieldByKey('mood')?.type,
        VariableValueType.string,
      );
      expect(result.draftPack.rules, isNotEmpty);
      expect(result.warnings, isNotEmpty);
      expect(result.detectedFeatures, contains('non_translatable_js'));
    });
  });

  group('SqliteRuleRepository', () {
    test('persists RulePack with CAS revision and broadcasts changes', () async {
      final store = _FakeSqliteDocumentStore();
      final repo = SqliteRuleRepository(store: store);

      const packV1 = RulePack(
        id: 'p1',
        name: 'Session Pack',
        version: 1,
        variableSchema: VariableSchemaSet(
          id: 's1',
          fields: [
            VariableFieldSchema(
              key: 'sanity',
              label: '理智',
              type: VariableValueType.number,
              defaultValue: 80,
              minValue: 0,
              maxValue: 100,
            ),
          ],
        ),
        rules: [
          RuleDefinition(
            id: 'r1',
            name: 'Sanity check',
            trigger: RuleTriggerEvent.beforeSend,
            actions: [RuleAction.incrementVariable(key: 'sanity', delta: -5)],
          ),
        ],
      );

      final watched = <StoredRulePack>[];
      final sub = repo.watchChanges('chat-1').listen(watched.add);

      final rev1 = await repo.savePack('chat-1', packV1);
      expect(rev1, 1);

      final loaded = await repo.loadPack('chat-1');
      expect(loaded, isNotNull);
      expect(loaded!.revision, 1);
      expect(loaded.pack.variableSchema.fields.single.key, 'sanity');

      // CAS 冲突检测：错误 revision 必须抛出 conflict。
      await expectLater(
        () => repo.savePack('chat-1', packV1, expectedRevision: 99),
        throwsA(isA<SqliteStoreException>()),
      );

      final rev2 = await repo.savePack(
        'chat-1',
        packV1.copyWith(name: 'Updated Pack'),
        expectedRevision: rev1,
      );
      expect(rev2, 2);

      await Future<void>.delayed(Duration.zero);
      expect(watched.length, 2);
      expect(watched.last.pack.name, 'Updated Pack');

      await sub.cancel();
      await repo.dispose();
    });
  });
}
