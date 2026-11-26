// 验证消息候选对齐、深冻结、隐私和不透明数据的资源边界。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_opaque_data.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';

Matcher failure(ChatSessionFailureKind kind) => throwsA(
  isA<ChatSessionFailure>().having((e) => e.kind, 'kind', kind));

ChatMessageRecord message({List<String>? swipes, int swipeId = 0,
  List<Map<String, Object?>> variables = const [],
  List<Map<String, Object?>> swipeInfo = const [],
  Map<String, Object?> extra = const {}}) => ChatMessageRecord(
    id: 'msg-test', role: ChatMessageRole.assistant, name: '角色', hidden: false,
    mes: swipes == null || swipeId < 0 || swipeId >= swipes.length ? 'a' : swipes[swipeId],
    swipes: swipes, swipeId: swipeId, variables: variables, swipeInfo: swipeInfo,
    extra: extra, createdAt: DateTime.utc(2026));

void main() {
  test('pads per-swipe data and selection preserves identity and all candidates', () {
    final original = message(swipes: ['a', 'b'], variables: [{'v': 1}]);
    expect(original.variables, [{'v': 1}, {}]);
    expect(original.swipeInfo, [{}, {}]);
    final next = original.selectSwipe(1)!;
    expect(next.id, original.id);
    expect(next.mes, 'b');
    expect(next.selectedVariables, isEmpty);
    expect(next.swipes, ['a', 'b']);
    expect(original.selectSwipe(-1), isNull);
    expect(original.selectSwipe(2), isNull);
    expect(original.swipeId, 0);
  });

  test('nested values detach and become immutable at every level', () {
    final list = <Object?>[1, {'nested': true}];
    final input = <String, Object?>{'private': list};
    final value = message(extra: input, variables: [input], swipeInfo: [input]);
    list.add('later');
    input.clear();
    expect(value.extra['private'], hasLength(2));
    expect(() => value.extra.clear(), throwsUnsupportedError);
    expect(() => (value.extra['private'] as List).clear(), throwsUnsupportedError);
    expect(() => value.variables.clear(), throwsUnsupportedError);
    expect(value.toString(), isNot(contains('private')));
  });

  test('legacy edit affects selected candidate; deletion erases old text and per-swipe data', () {
    final value = message(swipes: ['a', 'b'], swipeId: 1, variables: [{'x': 1}, {'x': 2}]);
    final edited = value.withLegacyText('edited', hidden: false);
    expect(edited.swipes, ['a', 'edited']);
    expect(edited.variables, value.variables);
    final deleted = value.withLegacyText('', hidden: true, deleted: true);
    expect(deleted.swipes, ['']);
    expect(deleted.variables, [{}]);
    expect(deleted.swipeInfo, [{}]);
  });

  test('rejects empty candidates, invalid indices and excessive aligned data', () {
    for (final action in <void Function()>[
      () => message(swipes: []),
      () => message(swipeId: -1),
      () => message(swipeId: 1),
      () => message(variables: [{}, {}]),
      () => message(swipeInfo: [{}, {}]),
      () => ChatMessageRecord(id: 'msg-test', role: ChatMessageRole.user, name: '',
        hidden: false, mes: 'mismatch', swipes: ['other'], createdAt: DateTime.utc(2026)),
    ]) {
      expect(action, failure(ChatSessionFailureKind.invalidRecord));
    }
    expect(() => message(swipes: List.filled(17, 'a')), failure(ChatSessionFailureKind.tooLarge));
    expect(() => message(variables: List.filled(17, <String, Object?>{})),
      failure(ChatSessionFailureKind.tooLarge));
    expect(() => message(swipeInfo: List.filled(17, <String, Object?>{})),
      failure(ChatSessionFailureKind.tooLarge));
  });

  test('bounds names IDs and every candidate body, including unselected text', () {
    ChatMessageRecord build({String id = 'msg-boundary', String name = '',
      ChatMessageRole role = ChatMessageRole.assistant, String text = 'ok',
      List<String>? swipes}) => ChatMessageRecord(id: id, role: role, name: name,
        hidden: false, mes: text, swipes: swipes, createdAt: DateTime.utc(2026));
    expect(build(id: 'msg-${'a' * 156}', name: '名' * 160).id.length, 160);
    expect(() => build(id: 'msg-${'a' * 157}'), failure(ChatSessionFailureKind.tooLarge));
    expect(() => build(name: '名' * 161), failure(ChatSessionFailureKind.tooLarge));
    for (final id in ['', 'msg-', 'msg-bad\n', 'msg-UPPER', '../message']) {
      expect(() => build(id: id), failure(ChatSessionFailureKind.invalidRecord));
    }
    final userLimit = 'u' * ChatMessageLimits.user;
    expect(build(role: ChatMessageRole.user, text: userLimit).mes, userLimit);
    expect(() => build(role: ChatMessageRole.user, text: '${userLimit}u'),
      failure(ChatSessionFailureKind.tooLarge));
    final replyLimit = 'a' * ChatMessageLimits.assistant;
    expect(build(text: replyLimit).mes, replyLimit);
    expect(() => build(swipes: ['ok', '${replyLimit}a']),
      failure(ChatSessionFailureKind.tooLarge));
  });

  test('opaque limits count UTF-8 JSON bytes including escapes exactly', () {
    final overhead = utf8.encode(jsonEncode({'x': ''})).length;
    final exact = {'x': 'a' * (ChatOpaqueData.maxBytes - overhead)};
    expect(ChatOpaqueData.freeze(exact), exact);
    expect(() => ChatOpaqueData.freeze({'x': '${exact['x']}a'}), failure(ChatSessionFailureKind.tooLarge));
    expect(() => message(extra: {'x': '界' * (ChatOpaqueData.maxBytes ~/ 2)}),
      failure(ChatSessionFailureKind.tooLarge));
    expect(() => message(extra: {'x': '\n' * (ChatOpaqueData.maxBytes ~/ 2)}),
      failure(ChatSessionFailureKind.tooLarge));
  });

  test('opaque depth keys nodes cycles and non-JSON values are bounded', () {
    final exactKeys = <String, Object?>{
      for (var i = 0; i < ChatOpaqueData.maxKeys; i++) '$i': null,
    };
    expect(ChatOpaqueData.freeze(exactKeys), exactKeys);
    Map<String, Object?> exactDepth = {};
    for (var i = 0; i < ChatOpaqueData.maxDepth; i++) {
      exactDepth = {'x': exactDepth};
    }
    expect(ChatOpaqueData.freeze(exactDepth), exactDepth);
    Map<String, Object?> nested = {};
    for (var i = 0; i <= ChatOpaqueData.maxDepth; i++) {
      nested = {'x': nested};
    }
    final tooDeep = nested;
    expect(() => message(extra: tooDeep), failure(ChatSessionFailureKind.tooLarge));
    expect(() => message(extra: {for (var i = 0; i <= ChatOpaqueData.maxKeys; i++) '$i': null}),
      failure(ChatSessionFailureKind.tooLarge));
    expect(() => message(extra: {'x': List.filled(ChatOpaqueData.maxNodes + 1, null)}),
      failure(ChatSessionFailureKind.tooLarge));
    final cycle = <String, Object?>{};
    cycle['x'] = cycle;
    expect(() => message(extra: cycle), failure(ChatSessionFailureKind.tooLarge));
    for (final value in [double.nan, double.infinity, Object(), {1: 'bad key'}]) {
      expect(() => message(extra: {'x': value}), failure(ChatSessionFailureKind.invalidRecord));
    }
  });
}
