// 验证独立 ST DTO 的深度冻结、缺省字段、稀疏 swipe 数据及日志脱敏。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/models/st_chat_document.dart';
import 'package:nyx/features/stories/data/services/st_chat_wire_value.dart';
import 'package:nyx/features/stories/domain/models/chat_transfer_failure.dart';

void main() {
  test('header message and nested unknown values are copied and immutable', () {
    final nested = <String, Object?>{'token': 'synthetic-private'};
    final source = <String, Object?>{'mes': '合成正文', 'extra': nested};
    final sourceHeader = <String, Object?>{'chat_metadata': nested};
    final message = StChatMessage.fromJson(source);
    final messages = [message];
    final document = StChatDocument(
      header: StChatHeader.fromJson(sourceHeader), messages: messages,
    );
    nested['token'] = 'changed';
    source['mes'] = 'changed';
    messages.clear();
    expect(document.messages.single.text, '合成正文');
    expect(message.extra?['token'], 'synthetic-private');
    expect((document.header.fields['chat_metadata'] as Map)['token'], 'synthetic-private');
    expect(() => message.fields['mes'] = 'changed', throwsUnsupportedError);
    expect(() => message.extra!['token'] = 'changed', throwsUnsupportedError);
    expect(() => document.messages.clear(), throwsUnsupportedError);
    expect(() => document.header.fields.clear(), throwsUnsupportedError);
    expect(document.toString(), isNot(contains('synthetic-private')));
    expect(message.toString(), isNot(contains('合成正文')));
    expect(document.header.toString(), isNot(contains('synthetic-private')));
  });

  test('selected metadata and variables use independent sparse arrays', () {
    final message = StChatMessage.fromJson({
      'mes': '当前正文', 'swipes': ['旧候选', '另一候选', '当前正文'], 'swipe_id': 2,
      'swipe_info': [null, {'extra': {'synthetic': true}}],
      'variables': [null, {'counter': 1}, {'counter': 2}],
      'extra': {'fallback': true},
    });
    expect(message.selectedSwipeInfo, isNull);
    expect(message.effectiveExtra, {'fallback': true});
    expect(message.selectedVariables, {'counter': 2});
    expect(() => message.variables!.clear(), throwsUnsupportedError);
    expect(() => message.swipes.clear(), throwsUnsupportedError);
    expect(() => (message.variables![2] as Map)['counter'] = 3, throwsUnsupportedError);
  });

  test('missing arrays return null and fallback text without adding keys', () {
    final message = StChatMessage.fromJson({'mes': '合成正文'});
    expect(message.selectedSwipeIndex, 0);
    expect(message.swipes, ['合成正文']);
    expect(message.swipeInfo, isNull);
    expect(message.variables, isNull);
    expect(message.selectedVariables, isNull);
    expect(message.selectedSwipeInfo, isNull);
    expect(message.effectiveExtra, isNull);
    expect(message.name, isNull);
    expect(message.isHidden, isFalse);
    expect(message.fields.keys, ['mes']);
  });

  test('selected info overrides envelope type including an empty object', () {
    final fields = <String, Object?>{
      'mes': 'same', 'swipes': ['same', 'same', 'same', 'same'],
      'extra': {'type': 'comment'},
      'swipe_info': [{'type': 'narrator'}, {'type': 'comment'}, {}, null],
    };
    for (var index = 0; index < 4; index++) {
      final row = StChatMessage.fromJson({...fields, 'swipe_id': index});
      expect(row.isNarrator, index == 0);
      expect(row.isComment, index == 1 || index == 3);
      expect(row.fields, {...fields, 'swipe_id': index});
    }
  });

  test('empty or mismatched swipe arrays do not replace mes or lose fields', () {
    final fields = <String, Object?>{
      'mes': '当前合成正文', 'swipes': <String>[], 'swipe_id': 3,
      'swipe_info': [null], 'variables': [],
    };
    final message = StChatMessage.fromJson(fields);
    expect(message.fields, fields);
    expect(message.text, '当前合成正文');
    expect(message.swipes, isEmpty);
    expect(message.selectedVariables, isNull);
    expect(message.selectedSwipeInfo, isNull);
  });

  test('document message count and header names have independent limits', () {
    final header = StChatHeader.fromJson({'chat_metadata': {}});
    expect(() => StChatDocument(header: header, messages: []), throwsA(
      isA<ChatTransferFailure>().having((failure) => failure.issue, 'issue',
        ChatTransferIssue.unsupported),
    ));
    final message = StChatMessage.fromJson({'mes': ''});
    expect(() => StChatDocument(header: header, messages: List.filled(
      StChatWireLimits.maxMessages + 1, message,
    )), throwsA(isA<ChatTransferFailure>().having((failure) => failure.issue,
      'issue', ChatTransferIssue.tooLarge)));
    expect(() => StChatHeader.fromJson({
      'chat_metadata': {}, 'user_name': 'x' * (StChatWireLimits.maxNameLength + 1),
    }), throwsA(isA<ChatTransferFailure>().having((failure) => failure.issue,
      'issue', ChatTransferIssue.tooLarge)));
  });
}
