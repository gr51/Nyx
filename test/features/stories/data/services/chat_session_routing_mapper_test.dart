// 验证会话v1兼容与v2严格路由字段、历史引用独立性以及恢复复制不丢状态。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/data/services/chat_session_portrait_resolver.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_routing.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';

import '../../../../support/chat_session_storage_fixture.dart';

const _id = 'session-synthetic-1';
const _reference = ModelReference(
  providerId: 'deleted-provider',
  modelId: 'group/remote',
);
ChatSessionSnapshot _snapshot() => ChatSessionSnapshot(
  id: _id,
  character: storageCharacter(),
  opening: 'hello',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  revision: 1,
  routingCursors: const [
    ChatRoutingCursor(groupId: 'deleted-group', groupVersion: 3, nextIndex: 1),
  ],
  turns: [
    ChatTurn(
      id: 'turn-1',
      userText: 'question',
      routing: ChatTurnRouting(
        target: const RoutingModelTarget('deleted-group'),
        strategy: ModelRoutingStrategy.roundRobin,
        groupVersion: 3,
        rotationIndex: 0,
        attempts: const [
          ChatRouteAttempt(
            reference: _reference,
            result: ChatRouteResult.pending,
          ),
        ],
      ),
    ),
  ],
);
Map<String, dynamic> _document() =>
    jsonDecode(utf8.decode(ChatSessionMapper.encodeBytes(_snapshot())))
        as Map<String, dynamic>;
ChatSessionSnapshot _decode(Map<String, dynamic> document) =>
    ChatSessionMapper.decode(utf8.encode(jsonEncode(document)), fileId: _id);

void main() {
  test(
    'strict v1 read keeps provenance unknown; writing upgrades to explicit v2',
    () {
      final legacy = _document()..['version'] = 1;
      legacy.remove('routingCursors');
      stripFieldsAfterV5(legacy);
      legacy.remove('pluginGrants');
      legacy.remove('modelTarget');
      legacy.remove('appearance');
      legacy.remove('resources');
      for (final turn in legacy['turns'] as List) {
        (turn as Map)
          ..remove('routing')
          ..remove('resources');
      }
      final result = _decode(legacy);
      expect(result.routingCursors, isEmpty);
      expect(result.turns.single.routing, isNull);
      final written = ChatSessionMapper.encode(result);
      expect(written['version'], ChatSessionMapper.currentVersion);
      expect(written['routingCursors'], isEmpty);
      expect((written['turns'] as List).single['replies'][0]['routing'], isNull);
      legacy['routingCursors'] = [];
      expect(() => _decode(legacy), throwsA(isA<ChatSessionFailure>()));
    },
  );

  test(
    'v2 recovery retains deleted references, cursor, snapshot and reply copies',
    () {
      final document = _document()..['version'] = 2;
      document.remove('modelTarget');
      document.remove('pluginGrants');
      stripFieldsAfterV5(document);
      document.remove('appearance');
      document.remove('resources');
      for (final turn in document['turns'] as List) {
        (turn as Map).remove('resources');
      }
      final result = _decode(document);
      expect(result.routingCursors.single.nextIndex, 1);
      final turn = result.turns.single;
      expect(turn.routing!.target, const RoutingModelTarget('deleted-group'));
      expect(turn.routing!.attempts.single.reference, _reference);
      expect(turn.routing!.attempts.single.result, ChatRouteResult.interrupted);
      expect(turn.routing!.rotationIndex, 0);
      expect(
        turn.withReply(text: 'reply', status: ChatTurnStatus.complete).routing,
        same(turn.routing),
      );
      final memory = ChatSession.fromSnapshot(result);
      expect(memory.snapshot().routingCursors.single.groupVersion, 3);
      expect(ChatSessionMapper.encode(memory.snapshot())['version'], ChatSessionMapper.currentVersion);
    },
  );

  test('portrait restoration preserves all routing state', () async {
    final directory = await Directory.systemTemp.createTemp(
      'nyx-routing-portrait-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final importedId = 'import-${'a' * 64}';
    final portraitDirectory = Directory(
      '${directory.path}/characters-v1/$importedId',
    );
    await portraitDirectory.create(recursive: true);
    await File('${portraitDirectory.path}/portrait.png').writeAsBytes([0]);
    final original = _snapshot();
    final imported = ChatSessionSnapshot(
      id: original.id,
      character: storageCharacter(id: importedId),
      opening: original.opening,
      createdAt: original.createdAt,
      updatedAt: original.updatedAt,
      revision: original.revision,
      turns: original.turns,
      routingCursors: original.routingCursors,
    );
    final restored = await restoreChatSessionPortrait(imported, directory);
    expect(restored.character.portraitPath, isNotNull);
    expect(restored.routingCursors.single.nextIndex, 1);
    expect(restored.turns.single.routing!.rotationIndex, 0);
  });

  test('routing and cursor collections are detached and immutable', () {
    final attempts = <ChatRouteAttempt>[];
    final routing = ChatTurnRouting(
      target: const DirectModelTarget(_reference),
      strategy: ModelRoutingStrategy.manual,
      attempts: attempts,
    );
    attempts.add(
      const ChatRouteAttempt(
        reference: _reference,
        result: ChatRouteResult.complete,
      ),
    );
    expect(routing.attempts, isEmpty);
    expect(() => routing.attempts.clear(), throwsUnsupportedError);
    expect(() => _snapshot().routingCursors.clear(), throwsUnsupportedError);
  });

  final invalid = <String, void Function(Map<String, dynamic>)>{
    'v2 missing cursor': (d) => d.remove('routingCursors'),
    'v2 missing routing': (d) => (d['turns'][0]['replies'][0] as Map).remove('routing'),
    'unknown routing field': (d) =>
        d['turns'][0]['replies'][0]['routing']['apiKey'] = 'private',
    'duplicate cursor': (d) =>
        (d['routingCursors'] as List).add(d['routingCursors'][0]),
    'over-limit cursors': (d) =>
        d['routingCursors'] = List.filled(65, d['routingCursors'][0]),
    'unknown cursor field': (d) =>
        d['routingCursors'][0]['baseUrl'] = 'https://private.invalid',
    'cursor negative index': (d) => d['routingCursors'][0]['nextIndex'] = -1,
    'cursor excessive index': (d) => d['routingCursors'][0]['nextIndex'] = 8,
    'cursor invalid id': (d) => d['routingCursors'][0]['groupId'] = 'bad/path',
    'cursor invalid version': (d) => d['routingCursors'][0]['groupVersion'] = 0,
    'fractional index': (d) => d['turns'][0]['replies'][0]['routing']['rotationIndex'] = 0.5,
    'bad strategy': (d) => d['turns'][0]['replies'][0]['routing']['strategy'] = 'random',
    'missing version': (d) => d['turns'][0]['replies'][0]['routing']['groupVersion'] = null,
    'manual index': (d) => d['turns'][0]['replies'][0]['routing']['strategy'] = 'manual',
    'unknown target kind': (d) =>
        d['turns'][0]['replies'][0]['routing']['target']['kind'] = 'unknown',
    'invalid provider id': (d) =>
        d['turns'][0]['replies'][0]['routing']['attempts'][0]['reference']['providerId'] =
            'bad/path',
    'invalid model id': (d) =>
        d['turns'][0]['replies'][0]['routing']['attempts'][0]['reference']['modelId'] =
            'bad model',
    'duplicate attempt': (d) => (d['turns'][0]['replies'][0]['routing']['attempts'] as List)
        .add(d['turns'][0]['replies'][0]['routing']['attempts'][0]),
    'failed without failure': (d) =>
        d['turns'][0]['replies'][0]['routing']['attempts'][0]['result'] = 'failed',
    'raw diagnostic': (d) =>
        d['turns'][0]['replies'][0]['routing']['attempts'][0]['error'] = 'private',
    'unknown result': (d) =>
        d['turns'][0]['replies'][0]['routing']['attempts'][0]['result'] = 'unknown',
  };
  for (final entry in invalid.entries) {
    test('strictly rejects ${entry.key}', () {
      final document = _document();
      entry.value(document);
      expect(() => _decode(document), throwsA(isA<ChatSessionFailure>()));
    });
  }

  for (final status in [null, 99, 200, 600, '503']) {
    test('rejected response status $status is invalid persisted evidence', () {
      final document = _document();
      final attempt = document['turns'][0]['replies'][0]['routing']['attempts'][0] as Map;
      attempt['result'] = 'failed';
      attempt['failure'] = {
        'kind': 'request',
        'phase': 'responseRejected',
        'statusCode': status,
      };
      expect(() => _decode(document), throwsA(isA<ChatSessionFailure>()));
    });
  }

  test('ordered results roundtrip allowlisted evidence without credentials or raw errors', () {
    final original = _snapshot();
    final route = ChatTurnRouting(
      target: const RoutingModelTarget('old-route'),
      strategy: ModelRoutingStrategy.ordered,
      groupVersion: 1,
      attempts: const [
        ChatRouteAttempt(
          reference: _reference,
          result: ChatRouteResult.failed,
          failure: ChatFailure(
            ChatFailureKind.request,
            phase: ChatFailurePhase.responseRejected,
            statusCode: 503,
          ),
        ),
        ChatRouteAttempt(
          reference: ModelReference(
            providerId: 'other-provider',
            modelId: 'other',
          ),
          result: ChatRouteResult.complete,
        ),
      ],
    );
    final snapshot = ChatSessionSnapshot(
      id: original.id,
      character: original.character,
      opening: original.opening,
      createdAt: original.createdAt,
      updatedAt: original.updatedAt,
      revision: 1,
      turns: [
        original.turns.single
            .withReply(text: 'reply', status: ChatTurnStatus.complete)
            .withRouting(route),
      ],
    );
    final bytes = ChatSessionMapper.encodeBytes(snapshot);
    final restored = ChatSessionMapper.decode(bytes, fileId: _id);
    expect(
      restored.turns.single.routing!.attempts.first.failure!.statusCode,
      503,
    );
    final text = utf8.decode(bytes);
    for (final key in [
      'baseUrl',
      'apiKey',
      'Authorization',
      'rawError',
      'connection',
    ]) {
      expect(text, isNot(contains(key)));
    }
  });
}
