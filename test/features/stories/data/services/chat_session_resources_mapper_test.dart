// 验证会话的资源引用与角色自带世界书的引用、旧短语迁移，严格拒绝正文、短语钉选和非法修订。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_pin.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';

import '../../../../support/chat_session_storage_fixture.dart';

const _card = CharacterCard(
  id: 'mapper-card',
  name: '合成',
  description: '',
  tags: [],
  openingMessage: 'hello',
);
ChatSession _session() =>
    ChatSession(_card, id: 'session-resources', now: DateTime.utc(2026))
      ..resources = ChatResourceSelection(
        presetMode: ChatPresetMode.selected,
        presetId: 'removed',
        characterWorldbookId: 'lore-mapper-card',
        worldbookIds: ['book-b', 'book-a'],
        regexRuleIds: ['rule-a'],
        quickPhraseIds: ['phrase-a'],
      )
      ..turns.add(
        const ChatTurn(
          id: 'turn-resource',
          userText: 'raw',
          resourcePins: [
            ChatResourcePin(
              kind: ResourceKind.preset,
              id: 'removed',
              revision: 7,
            ),
          ],
        ),
      );
Map<String, dynamic> _document() => jsonDecode(
  utf8.decode(ChatSessionMapper.encodeBytes(_session().snapshot())),
) as Map<String, dynamic>;
void main() {
  test('v5 保存选择与修订，恢复复制不丢引用或钉选且没有资源正文', () {
    final original = _session();
    final bytes = ChatSessionMapper.encodeBytes(original.snapshot());
    final decoded = ChatSessionMapper.decode(bytes, fileId: original.id);
    expect(decoded.resources, original.resources);
    expect(
      decoded.turns.single.resourcePins,
      original.turns.single.resourcePins,
    );
    expect(
      decoded.turns.single
          .withReply(text: 'answer', status: ChatTurnStatus.complete)
          .resourcePins,
      original.turns.single.resourcePins,
    );
    expect(
      ChatSession.fromSnapshot(decoded).snapshot().resources,
      original.resources,
    );
    expect(decoded.wasInterrupted, isTrue);
    final written = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    // The card keeps its own system prompt; resource bodies stay out.
    expect(
      jsonEncode([written['resources'], written['turns']]),
      isNot(contains('systemPrompt')),
    );
    expect(
      () => decoded.turns.single.resourcePins!.clear(),
      throwsUnsupportedError,
    );
  });
  for (final version in [1, 2, 3]) {
    test('v$version 沿用全局选择但历史 pin 为未知，写回升级 v8', () {
      final doc = _document()
        ..['version'] = version
        ..remove('pluginGrants')
        ..remove('resources');
      stripFieldsAfterV5(doc);
      if (version < 3) {
        doc
          ..remove('modelTarget')
          ..remove('appearance');
      }
      if (version < 2) {
        doc.remove('routingCursors');
      }
      for (final turn in doc['turns'] as List) {
        (turn as Map).remove('resources');
        if (version < 2) {
          turn.remove('routing');
        }
      }
      final restored = ChatSessionMapper.decode(
        utf8.encode(jsonEncode(doc)),
        fileId: 'session-resources',
      );
      expect(restored.resources, const ChatResourceSelection.empty());
      expect(restored.turns.single.resourcePins, isNull);
      expect(ChatSessionMapper.encode(restored)['version'], ChatSessionMapper.currentVersion);
    });
  }
  test('v4 plugins 只迁短语引用，顺序保留且可反复读取', () {
    final document = _document()..['version'] = 4;
    document.remove('pluginGrants');
    stripFieldsAfterV5(document);
    final resources = document['resources'] as Map<String, dynamic>;
    resources['plugins'] = resources.remove('quickPhrases');
    final bytes = utf8.encode(jsonEncode(document));
    for (var i = 0; i < 2; i++) {
      final restored = ChatSessionMapper.decode(
        bytes,
        fileId: 'session-resources',
      );
      expect(restored.resources.quickPhraseIds, ['phrase-a']);
      expect(restored.pluginGrants, isEmpty);
      expect(restored.resources.worldbookIds, ['book-b', 'book-a']);
      expect(restored.resources.characterWorldbookId, isNull);
      final written = ChatSessionMapper.encode(restored);
      expect(written['version'], ChatSessionMapper.currentVersion);
      final selection = written['resources'] as Map;
      expect(selection['quickPhrases'], ['phrase-a']);
      expect(selection.containsKey('plugins'), isFalse);
      expect(selection.containsKey('pluginGrants'), isFalse);
    }
  });
  final invalid = <String, void Function(Map<String, dynamic>)>{
    'v5混入旧短语字段': (d) => d['resources']['plugins'] = ['phrase-a'],
    'v4混入新短语字段': (d) => d['version'] = 4,
    '短语钉选': (d) => d['turns'][0]['replies'][0]['resources'][0]['kind'] = 'quickPhrase',
    '正文注入': (d) => d['resources']['systemPrompt'] = 'not-allowed',
    '重复选择': (d) => d['resources']['worldbooks'] = ['book-a', 'book-a'],
    '越界标识': (d) => d['resources']['presetId'] = '../outside',
    '缺少角色世界书字段': (d) => d['resources'].remove('characterWorldbook'),
    '角色世界书标识越界': (d) => d['resources']['characterWorldbook'] = '../x',
    '角色世界书标识错型': (d) => d['resources']['characterWorldbook'] = 7,
    '非法模式': (d) => d['resources']['presetMode'] = 'fallback',
    '关闭却带预设': (d) => d['resources']['presetMode'] = 'none',
    '插件钉选': (d) => d['turns'][0]['replies'][0]['resources'][0]['kind'] = 'plugin',
    '零修订': (d) => d['turns'][0]['replies'][0]['resources'][0]['revision'] = 0,
    '多余钉选字段': (d) => d['turns'][0]['replies'][0]['resources'][0]['content'] = 'not-allowed',
  };
  test('角色世界书引用可为空，也不要求目录里有这本书', () {
    for (final own in [null, 'lore-mapper-card']) {
      final session = _session();
      session.resources = session.resources.withCharacterWorldbook(own);
      final restored = ChatSessionMapper.decode(
        ChatSessionMapper.encodeBytes(session.snapshot()),
        fileId: session.id,
      );
      expect(restored.resources.characterWorldbookId, own);
      expect(restored.resources, session.resources);
    }
  });
  test('一回合最多钉住一个预设、角色世界书与两类各 32 项', () {
    Map<String, Object?> pin(String kind, int index) => {
      'kind': kind,
      'id': '$kind-$index',
      'revision': 1,
    };
    final most = [
      pin('preset', 0),
      for (var index = 0; index < 33; index++) pin('worldbook', index),
      for (var index = 0; index < 32; index++) pin('regex', index),
    ];
    ChatSessionSnapshot decode(List<Map<String, Object?>> pins) {
      final document = _document();
      (document['turns'] as List).single['replies'][0]['resources'] = pins;
      return ChatSessionMapper.decode(
        utf8.encode(jsonEncode(document)),
        fileId: 'session-resources',
      );
    }

    expect(decode(most).turns.single.resourcePins, hasLength(66));
    expect(
      () => decode([...most, pin('regex', 32)]),
      throwsA(isA<ChatSessionFailure>()),
    );
  });
  for (final entry in invalid.entries) {
    test('严格拒绝${entry.key}', () {
      final doc = _document();
      entry.value(doc);
      expect(
        () => ChatSessionMapper.decode(
          utf8.encode(jsonEncode(doc)),
          fileId: 'session-resources',
        ),
        throwsA(isA<ChatSessionFailure>()),
      );
    });
  }
}
