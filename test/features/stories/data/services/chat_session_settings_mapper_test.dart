// 验证会话设置的三版本兼容、严格引用校验及中断恢复透传。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_appearance_overrides.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';

import '../../../../support/chat_session_storage_fixture.dart';

const _card = CharacterCard(
  id: 'synthetic',
  name: 'Synthetic',
  description: '',
  tags: [],
  openingMessage: 'Hi',
);
const _target = DirectModelTarget(
  ModelReference(providerId: 'provider-test', modelId: 'family/model'),
);

void main() {
  ChatSession session() =>
      ChatSession(_card, id: 'session-settings', now: DateTime.utc(2026));
  test(
    'v3 roundtrips detached target and appearance with complete model ID',
    () {
      final value = session()
        ..modelTarget = _target
        ..appearanceOverrides = ChatAppearanceOverrides(
          mode: ChatAppearanceMode.dark,
          readingSize: 17,
        );
      final document = ChatSessionMapper.encode(value.snapshot());
      expect(document['version'], ChatSessionMapper.currentVersion);
      final restored = ChatSessionMapper.decode(
        utf8.encode(jsonEncode(document)),
        fileId: value.id,
      );
      expect(restored.modelTarget, _target);
      expect(restored.appearanceOverrides, value.appearanceOverrides);
      expect(
        ChatSession.fromSnapshot(restored).snapshot().modelTarget,
        _target,
      );
      expect(document.keys, isNot(contains('providers')));
    },
  );
  for (final version in [1, 2]) {
    test('v$version defaults to global without losing a draft', () {
      final value = session()..draft = 'synthetic draft';
      final doc = ChatSessionMapper.encode(value.snapshot())
        ..['version'] = version
        ..remove('pluginGrants')
        ..remove('modelTarget')
        ..remove('appearance')
        ..remove('resources');
      stripFieldsAfterV5(doc);
      if (version == 1) doc.remove('routingCursors');
      final restored = ChatSessionMapper.decode(
        utf8.encode(jsonEncode(doc)),
        fileId: value.id,
      );
      expect(restored.modelTarget, isNull);
      expect(restored.appearanceOverrides, isNull);
      expect(restored.draft, 'synthetic draft');
    });
  }
  test('interrupted recovery preserves both settings and never resumes', () {
    final value = session()
      ..modelTarget = _target
      ..appearanceOverrides = ChatAppearanceOverrides(readingSize: 18)
      ..appendTurn(const ChatTurn(id: 'turn-settings', userText: 'synthetic'));
    final restored = ChatSessionMapper.decode(
      ChatSessionMapper.encodeBytes(value.snapshot()),
      fileId: value.id,
    );
    expect(restored.wasInterrupted, isTrue);
    expect(restored.modelTarget, _target);
    expect(restored.appearanceOverrides, value.appearanceOverrides);
    expect(restored.turns.single.status, ChatTurnStatus.stopped);
  });
  test(
    'missing catalog references remain readable but malformed references fail',
    () {
      final value = session()
        ..modelTarget = const RoutingModelTarget('group-removed');
      expect(
        ChatSessionMapper.decode(
          ChatSessionMapper.encodeBytes(value.snapshot()),
          fileId: value.id,
        ).modelTarget,
        value.modelTarget,
      );
      final doc = ChatSessionMapper.encode(value.snapshot())
        ..['modelTarget'] = {'kind': 'group', 'groupId': '../foreign'};
      expect(
        () => ChatSessionMapper.decode(
          utf8.encode(jsonEncode(doc)),
          fileId: value.id,
        ),
        throwsA(isA<ChatSessionFailure>()),
      );
    },
  );
}
