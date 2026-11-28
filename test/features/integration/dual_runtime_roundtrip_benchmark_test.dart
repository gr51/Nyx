// 以真实会话文件和 SQLite 验证原生持久化、独立回复变量、冷恢复与主机耗时回归。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/sqflite_document_store.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/features/rules/data/mappers/rule_pack_codec.dart';
import 'package:nyx/features/rules/data/repositories/sqlite_rule_repository.dart';
import 'package:nyx/features/rules/data/services/rule_backup_participant.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';
import 'package:nyx/features/rules/domain/models/variable_schema.dart';
import 'package:nyx/features/rules/domain/services/rule_engine.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/repositories/chat_session_repository.dart';
import 'package:nyx/features/tables/data/repositories/sqlite_table_repository.dart';
import 'package:nyx/features/tables/domain/models/table_batch.dart';
import 'package:nyx/features/tables/domain/models/table_query.dart';
import 'package:nyx/features/tables/domain/models/table_schema.dart';

import '../../support/chat_session_storage_fixture.dart';
import 'fault_injection_and_recovery_test.dart' show SqliteProcessHarness;

const _sessionId = 'session-native-roundtrip';
final _clock = DateTime.utc(2026, 11, 28, 8);

final class _LostAcknowledgement implements ChatSessionRepository {
  _LostAcknowledgement(this.delegate);

  final ChatSessionRepository delegate;
  bool loseNext = false;

  @override
  Future<ChatSessionsLoadResult> loadAll() => delegate.loadAll();

  @override
  Future<void> save(ChatSessionSnapshot snapshot) async {
    await delegate.save(snapshot);
    if (loseNext) {
      loseNext = false;
      throw const ChatSessionFailure(ChatSessionFailureKind.save);
    }
  }
}

RulePack _rules() => RulePack(
  id: 'native-rules',
  name: 'Progression rules',
  variableSchema: const VariableSchemaSet(
    id: 'native-vars',
    fields: [
      VariableFieldSchema(
        key: 'qi',
        label: 'Qi',
        type: VariableValueType.number,
        defaultValue: 0,
        minValue: 0,
        maxValue: 100,
      ),
      VariableFieldSchema(
        key: 'favor',
        label: 'Favor',
        type: VariableValueType.number,
        defaultValue: 0,
        minValue: 0,
        maxValue: 100,
      ),
    ],
  ),
  rules: const [
    RuleDefinition(
      id: 'practice',
      name: 'Practice',
      trigger: RuleTriggerEvent.afterReply,
      conditions: [
        RuleCondition(
          path: 'messageText',
          operator: RuleConditionOperator.contains,
          value: 'practice',
        ),
      ],
      actions: [RuleAction.incrementVariable(key: 'qi', delta: 7)],
    ),
    RuleDefinition(
      id: 'gift',
      name: 'Gift',
      trigger: RuleTriggerEvent.afterReply,
      conditions: [
        RuleCondition(
          path: 'messageText',
          operator: RuleConditionOperator.contains,
          value: 'gift',
        ),
      ],
      actions: [RuleAction.incrementVariable(key: 'favor', delta: 13)],
    ),
  ],
);

Future<Map<String, Object?>> _databaseSnapshot(
  SqliteNamespaceStore store,
) async => {
  for (final namespace in await store.namespaces())
    namespace: [
      for (final record in await store.readNamespace(namespace))
        {
          'key': record.key,
          'revision': record.revision,
          'updatedAt': record.updatedAt.toUtc().toIso8601String(),
          'document': jsonDecode(jsonEncode(record.document)),
        },
    ],
};

void _sameFields(Object? actual, Object? expected, [String path = r'$']) {
  if (expected is Map) {
    expect(actual, isA<Map>(), reason: path);
    final map = actual! as Map;
    expect(map.keys.toSet(), expected.keys.toSet(), reason: '$path keys');
    for (final key in expected.keys) {
      _sameFields(map[key], expected[key], '$path.$key');
    }
  } else if (expected is List) {
    expect(actual, isA<List>(), reason: path);
    final list = actual! as List;
    expect(list.length, expected.length, reason: '$path length');
    for (var index = 0; index < expected.length; index++) {
      _sameFields(list[index], expected[index], '$path[$index]');
    }
  } else {
    expect(actual, expected, reason: path);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'native sessions, per-swipe rule state and SQLite data survive cold reload',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'nyx-native-roundtrip-',
      );
      addTearDown(() => root.delete(recursive: true));
      final harness = SqliteProcessHarness();
      await harness.start();
      addTearDown(harness.close);
      SqfliteDocumentStore openStore() => SqfliteDocumentStore(
        singleInstance: false,
        documentsDirectory: () async => root,
      );
      final store = openStore();
      addTearDown(store.close);
      LocalChatSessionRepository openSessions() =>
          LocalChatSessionRepository(documentsDirectory: () async => root);
      final sessions = openSessions();
      final tables = SqliteTableRepository(store: store, now: () => _clock);
      addTearDown(tables.dispose);
      final rules = SqliteRuleRepository(store: store);
      addTearDown(rules.dispose);
      await rules.savePack(_sessionId, _rules());
      var table = await tables.createTable(
        _sessionId,
        TableSchema(
          id: 'inventory',
          name: 'Inventory',
          columns: const [
            TableColumn(id: 'name', name: 'Item', type: TableColumnType.text),
            TableColumn(
              id: 'count',
              name: 'Count',
              type: TableColumnType.number,
            ),
          ],
        ),
      );
      table = await tables.applyBatch(_sessionId, 'inventory', [
        for (var index = 0; index < 100; index++)
          TableBatchOp.insertRow(
            rowId: 'row-$index',
            cells: {'name': 'item-$index', 'count': index},
          ),
      ], expectedRevision: table.revision);
      final tableRevision = table.revision;
      final card = storageCharacter();
      final initial =
          storageSnapshot(
            id: _sessionId,
            character: card,
            createdAt: _clock,
            updatedAt: _clock,
            turns: const [],
          ).copyWith(
            messageStream: ChatMessageStream(
              messages: [
                ChatMessageRecord(
                  id: 'msg-user-fixed',
                  role: ChatMessageRole.user,
                  name: '',
                  hidden: false,
                  mes: 'What next?',
                  createdAt: _clock,
                ),
                ChatMessageRecord(
                  id: 'msg-assistant-fixed',
                  role: ChatMessageRole.assistant,
                  name: card.name,
                  hidden: false,
                  mes: 'Waiting',
                  createdAt: _clock,
                ),
              ],
              characterVariables: const {'characterFlag': true},
              chatMetadata: const {
                'variables': {'chapter': 3},
                'ruleState': {'enabled': true},
              },
            ),
          );
      await sessions.save(initial);
      Future<ChatSessionSnapshot> load() async =>
          (await sessions.loadAll()).sessions.single;
      final acknowledgements = _LostAcknowledgement(sessions);
      final pack = (await rules.loadPack(_sessionId))!.pack;
      final candidateVariables = <Map<String, Object?>>[];
      const texts = ['practice session', 'gift received'];

      for (var swipe = 0; swipe < texts.length; swipe++) {
        final evaluated = const RuleEngine().evaluate(
          pack: pack,
          event: RuleTriggerEvent.afterReply,
          context: RuleExecutionContext(
            messageId: 'msg-assistant-fixed',
            eventId: 'reply-complete',
            swipeIndex: swipe,
            messageText: texts[swipe],
          ),
        );
        expect(evaluated.duplicateEvent, isFalse);
        expect(evaluated.matchedRuleIds, [swipe == 0 ? 'practice' : 'gift']);
        candidateVariables.add({
          ...evaluated.variables,
          '_processed': evaluated.processedEventKeys.toList()..sort(),
        });
        final current = await load();
        final messages = current.messageStream.messages;
        final assistant = messages.last;
        final updatedAssistant = ChatMessageRecord(
          id: assistant.id,
          role: assistant.role,
          name: assistant.name,
          hidden: assistant.hidden,
          mes: texts[swipe],
          createdAt: assistant.createdAt,
          swipes: texts.take(swipe + 1).toList(),
          swipeId: swipe,
          variables: candidateVariables,
          swipeInfo: [
            for (var index = 0; index <= swipe; index++)
              {'eventId': 'reply-complete', 'swipe': index},
          ],
          extra: assistant.extra,
        );
        final session = ChatSession.fromSnapshot(current);
        session.replaceMessageStream(
          current.messageStream.copyWith(
            messages: [...messages.take(messages.length - 1), updatedAssistant],
          ),
        );
        session.changed(_clock);
        final accepted = session.snapshot();
        if (swipe == 0) {
          acknowledgements.loseNext = true;
          await expectLater(acknowledgements.save(accepted), throwsA(anything));
          final committed = ChatSessionMapper.encode(await load());
          await acknowledgements.save(accepted);
          _sameFields(ChatSessionMapper.encode(await load()), committed);
          expect((await load()).messageStream.messages, hasLength(2));
        } else {
          await acknowledgements.save(accepted);
        }
        final saved = await load();
        expect(saved.revision, current.revision + 1);
        expect(
          saved.messageStream.messages.last.selectedVariables[swipe == 0
              ? 'qi'
              : 'favor'],
          swipe == 0 ? 7 : 13,
        );
      }

      final beforeSelection = await load();
      final selectionMessage = beforeSelection.messageStream.messages.last;
      final selectedMessage = selectionMessage.selectSwipe(0)!;
      final selectionSession = ChatSession.fromSnapshot(beforeSelection)
        ..replaceMessageStream(
          beforeSelection.messageStream.copyWith(
            messages: [
              ...beforeSelection.messageStream.messages.take(
                beforeSelection.messageStream.messages.length - 1,
              ),
              selectedMessage,
            ],
          ),
        );
      selectionSession.changed(_clock);
      await sessions.save(selectionSession.snapshot());
      final selected = await load();
      expect(selected.messageStream.messages.last.swipeId, 0);
      expect(selected.messageStream.messages.last.variables[0]['qi'], 7);
      expect(selected.messageStream.messages.last.variables[0]['favor'], 0);
      expect(selected.messageStream.messages.last.variables[1]['qi'], 0);
      expect(selected.messageStream.messages.last.variables[1]['favor'], 13);
      final baseline = ChatSessionMapper.encode(selected);
      final beforeTables = (await _databaseSnapshot(
        store,
      ))[SqliteTableRepository.namespace];
      final beforeRules = (await _databaseSnapshot(
        store,
      ))[SqliteRuleRepository.namespace];
      final persisted = await _databaseSnapshot(store);
      await store.close();

      final coldWatch = Stopwatch()..start();
      final coldStore = openStore();
      addTearDown(coldStore.close);
      final coldSession = (await openSessions().loadAll()).sessions.single;
      final coldTables = SqliteTableRepository(
        store: coldStore,
        now: () => _clock,
      );
      addTearDown(coldTables.dispose);
      final coldRules = SqliteRuleRepository(store: coldStore);
      addTearDown(coldRules.dispose);
      coldWatch.stop();
      _sameFields(ChatSessionMapper.encode(coldSession), baseline);
      _sameFields(await _databaseSnapshot(coldStore), persisted);
      expect(coldSession.messageStream.messages.map((message) => message.id), [
        'msg-user-fixed',
        'msg-assistant-fixed',
      ]);
      expect(
        (await coldTables.getTable(_sessionId, 'inventory'))!.revision,
        tableRevision,
      );
      final restoredPack = (await coldRules.loadPack(_sessionId))!.pack;
      _sameFields(
        RulePackCodec.toJson(restoredPack),
        RulePackCodec.toJson(pack),
      );

      final participant = RuleBackupParticipant(coldStore);
      final stage = Directory('${root.path}/rules-stage');
      await participant.collect(stage);
      final commit = await participant.publish(
        stage,
        Directory('${root.path}/rules-rollback'),
      );
      await commit.finalizeCommit();
      for (var swipe = 0; swipe < texts.length; swipe++) {
        final savedVariables =
            coldSession.messageStream.messages.last.variables[swipe];
        final replay = const RuleEngine().evaluate(
          pack: (await coldRules.loadPack(_sessionId))!.pack,
          event: RuleTriggerEvent.afterReply,
          context: RuleExecutionContext(
            variables: savedVariables,
            messageId: 'msg-assistant-fixed',
            swipeIndex: swipe,
            eventId: 'reply-complete',
            messageText: texts[swipe],
            processedEventKeys: (savedVariables['_processed']! as List)
                .cast<String>()
                .toSet(),
          ),
        );
        expect(replay.duplicateEvent, isTrue);
        expect(replay.matchedRuleIds, isEmpty);
        expect(replay.generationRequests, isEmpty);
        expect(replay.variables['qi'], savedVariables['qi']);
        expect(replay.variables['favor'], savedVariables['favor']);
      }
      _sameFields(await _databaseSnapshot(coldStore), persisted);
      _sameFields(
        ChatSessionMapper.encode(
          (await openSessions().loadAll()).sessions.single,
        ),
        baseline,
      );
      _sameFields(beforeTables, persisted[SqliteTableRepository.namespace]);
      _sameFields(beforeRules, persisted[SqliteRuleRepository.namespace]);

      final queries = <int>[];
      for (var index = 0; index < 21; index++) {
        final watch = Stopwatch()..start();
        final rows = await coldTables.queryRows(
          _sessionId,
          'inventory',
          TableQuery(limit: 50, sortByColumn: 'count', descending: true),
        );
        watch.stop();
        expect(rows, hasLength(50));
        expect(rows.first.cells['count'], 99);
        if (index > 0) queries.add(watch.elapsedMicroseconds);
      }
      queries.sort();
      final p95 = queries[(queries.length * .95).ceil() - 1];
      expect(p95, lessThan(const Duration(seconds: 2).inMicroseconds));
      expect(coldWatch.elapsed, lessThan(const Duration(seconds: 5)));
      // ignore: avoid_print
      print(
        jsonEncode({
          'benchmark': 'native-persistence-host-v1',
          'rows': 100,
          'query_samples': queries.length,
          'query_p95_us': p95,
          'cold_restore_us': coldWatch.elapsedMicroseconds,
        }),
      );
    },
  );
}
