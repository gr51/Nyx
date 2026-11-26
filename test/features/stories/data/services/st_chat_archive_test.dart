// 覆盖归档来源与内部身份绑定、持久化往返、不可证明来源拒绝及同名用户数据隔离。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/st_chat_archive.dart';
import 'package:nyx/features/stories/domain/models/chat_transfer_failure.dart';

Matcher get _unsupported => throwsA(isA<ChatTransferFailure>().having(
  (failure) => failure.issue, 'issue', ChatTransferIssue.unsupported,
));

void main() {
  test('ID binding survives JSON storage and map key order changes', () {
    final archive = StChatArchive.payload({
      'mes': 'synthetic-private', 'unknown': {'z': null, 'a': [1, {}]},
    }, name: 'synthetic', createdAt: '2026-01-01T00:00:00.000Z');
    final id = StChatArchive.messageId(archive);
    final stored = jsonDecode(jsonEncode(archive)) as Map<String, Object?>;
    final fields = stored['fields']! as Map<String, Object?>;
    final reordered = {
      ...stored, 'fields': {for (final key in fields.keys.toList().reversed) key: fields[key]},
    };
    expect(StChatArchive.message(id, {StChatArchive.key: reordered}), archive);
    final edited = StChatArchive.withExtraState(stored, 'absent');
    expect(StChatArchive.message(id, {StChatArchive.key: edited}), edited);
    expect(id, isNot(contains('synthetic-private')));
  });

  test('matching payload shape alone does not prove source', () {
    final archive = StChatArchive.payload({'mes': 'synthetic'});
    expect(StChatArchive.message('msg-native', {StChatArchive.key: archive}), isNull);
    expect(StChatArchive.header('session-native', {StChatArchive.key: archive}), isNull);
    expect(() => StChatArchive.message('msg-import-legacy', {
      StChatArchive.key: archive,
    }), _unsupported);
    final id = StChatArchive.messageId(archive);
    expect(() => StChatArchive.message(id, {}), _unsupported);
    expect(() => StChatArchive.message(id, {
      StChatArchive.key: {...archive, 'fields': {'mes': 'modified'}},
    }), _unsupported);
    expect(() => StChatArchive.message(id, {
      StChatArchive.key: {...archive, 'version': 1},
    }), _unsupported);
    expect(() => StChatArchive.message(id, {
      StChatArchive.key: {...archive, 'extraState': 'forged'},
    }), _unsupported);
  });

  test('header binding rejects a different header under the same session ID', () {
    final archive = StChatArchive.payload({'chat_metadata': {'raw': null}});
    final id = StChatArchive.sessionId(archive);
    expect(StChatArchive.header(id, {StChatArchive.key: archive}), archive);
    expect(() => StChatArchive.header(id, {
      StChatArchive.key: StChatArchive.payload({'chat_metadata': {}}),
    }), _unsupported);
  });

  test('wire state override rejects malformed and out of range source slots', () {
    final archive = StChatArchive.payload({'mes': 'synthetic'});
    final id = StChatArchive.messageId(archive);
    for (final edit in <Object?>[
      null, [], {'128': 'null'}, {'-1': 'null'}, {'01': 'null'}, {'0': 'invalid'},
    ]) {
      expect(() => StChatArchive.message(id, {
        StChatArchive.key: {...archive, 'swipeInfoState': edit},
      }), _unsupported);
    }
    expect(() => StChatArchive.withSwipeInfoState(archive, 128, 'null'), _unsupported);
    expect(() => StChatArchive.withExtraState(archive, 'invalid'), _unsupported);
  });
}
