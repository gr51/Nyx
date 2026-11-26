// 用自合成消息验证 ST JSONL 保真、物理错行、空白处理和各项资源上限，不使用外部语料。
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/models/st_chat_document.dart';
import 'package:nyx/features/stories/data/services/chat_jsonl_codec.dart';
import 'package:nyx/features/stories/data/services/st_chat_jsonl_codec.dart';
import 'package:nyx/features/stories/data/services/st_chat_wire_value.dart';
import 'package:nyx/features/stories/domain/models/chat_transfer_failure.dart';

const _header = <String, Object?>{
  'user_name': '合成用户',
  'character_name': '合成角色',
  'create_date': 'synthetic-date',
  'chat_metadata': {
    'variables': {'synthetic_chat_value': 3},
    'unknown_header_extension': [null, true, 2.5],
  },
  'unknown_root': {'inert': '<synthetic>'},
};

List<int> _bytes(List<Map<String, Object?>> messages) => utf8.encode(
  [_header, ...messages].map(jsonEncode).join('\n'),
);

Matcher _failure(ChatTransferIssue issue, int? line) => isA<ChatTransferFailure>()
    .having((failure) => failure.issue, 'issue', issue)
    .having((failure) => failure.lineNumber, 'lineNumber', line);

void main() {
  test('narrator hidden system names swipes metadata variables round trip', () {
    final rows = <Map<String, Object?>>[
      {
        'name': '合成旁白', 'mes': '合成场景提示', 'is_user': false,
        'is_system': false, 'extra': {'type': 'narrator', 'unknown': true},
      },
      {'name': '合成用户', 'mes': '合成问题甲', 'is_user': true},
      {'name': '合成用户', 'mes': '合成问题乙', 'is_user': true},
      {
        'name': '合成角色', 'mes': '当前合成回复', 'is_user': false,
        'is_system': true, 'is_hidden': false, 'send_date': 12345,
        'swipes': ['另一合成回复', '当前合成回复'], 'swipe_id': 1,
        'swipe_info': [
          {'send_date': 'synthetic-a', 'extra': {'model': 'synthetic-a'}},
          {
            'send_date': 'synthetic-b', 'gen_started': 1, 'gen_finished': 2,
            'extra': {'unknown_plugin': {'nested': [true, null, '合成值']}},
            'unknown_swipe_key': '合成标记',
          },
        ],
        'extra': {'type': 'assistant', 'unknown_extra': {'counter': 7}},
        'variables': [
          {'synthetic_value': 1}, {'synthetic_value': 2, 'nested': [1, 2]},
        ],
        'unknown_message_key': {'list': [false, null]},
      },
      {'mes': '', 'is_system': true},
      {'mes': '又一合成回复', 'is_user': false, 'is_hidden': true},
    ];
    final document = ChatJsonlCodec.decodeDocument(_bytes(rows));
    final hidden = document.messages[3];
    expect(document.header.fields, _header);
    expect(document.messages.map((message) => message.fields), rows);
    expect(document.messages.first.isNarrator, isTrue);
    expect(hidden.isSystem, isTrue);
    expect(hidden.isHidden, isTrue);
    expect(hidden.selectedSwipeIndex, 1);
    expect(hidden.selectedSwipeInfo, (rows[3]['swipe_info'] as List)[1]);
    expect(hidden.selectedVariables, (rows[3]['variables'] as List)[1]);
    expect(hidden.effectiveExtra, hidden.selectedSwipeInfo);

    final encoded = ChatJsonlCodec.encodeDocument(document);
    final again = ChatJsonlCodec.decodeDocument(encoded);
    expect(again.header.fields, _header);
    expect(again.messages.map((message) => message.fields), rows);
    expect(StChatJsonlCodec.encode(again), encoded);
  });

  test('BOM CRLF blank lines and missing final newline are accepted', () {
    final source = '\uFEFF\r\n  \r\n${jsonEncode(_header)}\r\n\r\n'
        '${jsonEncode({'mes': '合成正文', 'is_user': false})}\r\n \t\r\n';
    final document = StChatJsonlCodec.decode(utf8.encode(source));
    expect(document.messages.single.text, '合成正文');
    expect(StChatJsonlCodec.decode(_bytes([{'mes': '无末尾换行'}]))
        .messages.single.text, '无末尾换行');
  });

  test('deprecated header names and optional message flags remain absent', () {
    final source = utf8.encode('${jsonEncode({'chat_metadata': {}})}\n'
        '${jsonEncode({'mes': '合成正文', 'extra': null})}');
    final document = StChatJsonlCodec.decode(source);
    expect(document.messages.single.isUser, isFalse);
    final again = StChatJsonlCodec.decode(StChatJsonlCodec.encode(document));
    expect(again.header.fields.keys, ['chat_metadata']);
    expect(again.messages.single.fields, {'mes': '合成正文', 'extra': null});
  });

  test('physical malformed line counts blank lines and never leaks source', () {
    final source = '\n${jsonEncode(_header)}\n \n{"mes":"synthetic-private",oops}\n';
    expect(() => StChatJsonlCodec.decode(utf8.encode(source)),
        throwsA(_failure(ChatTransferIssue.malformed, 4)));
    try {
      StChatJsonlCodec.decode(utf8.encode(source));
      fail('Expected malformed synthetic JSONL');
    } on ChatTransferFailure catch (failure) {
      expect(failure.toString(), isNot(contains('synthetic-private')));
      expect(failure.toString(), contains('4'));
    }
  });

  test('absent null and false flags retain distinct wire states', () {
    for (final key in ['is_user', 'is_system', 'is_hidden']) {
      final rows = <Map<String, Object?>>[
        {'mes': '合成正文'},
        {'mes': '合成正文', key: null},
        {'mes': '合成正文', key: false},
      ];
      final restored = StChatJsonlCodec.decode(StChatJsonlCodec.encode(
        StChatJsonlCodec.decode(_bytes(rows)),
      ));
      expect(restored.messages.map((message) => message.fields), rows);
      expect(restored.messages[0].fields.containsKey(key), isFalse);
      expect(restored.messages[1].fields.containsKey(key), isTrue);
      expect(restored.messages[1].fields[key], isNull);
      expect(restored.messages[2].fields[key], isFalse);
    }
  });

  test('invalid UTF8 and non-object or invalid message schemas report rows', () {
    expect(() => StChatJsonlCodec.decode([
      ...utf8.encode('${jsonEncode(_header)}\n'), 0xff,
    ]), throwsA(_failure(ChatTransferIssue.malformed, 2)));
    for (final byte in [-1, 256]) {
      expect(() => StChatJsonlCodec.decode([
        ...utf8.encode('${jsonEncode(_header)}\n'), byte,
      ]), throwsA(_failure(ChatTransferIssue.malformed, 2)));
    }
    final invalidSchemas = ['[]', '{"mes":3}', '{"mes":"x","is_system":"yes"}',
      '{"mes":"x","is_user":0}', '{"mes":"x","swipes":[3]}',
      '{"mes":"x","swipe_info":[3]}', '{"mes":"x","variables":{}}',
      '{"mes":"x","swipes":["x"],"swipe_id":0.5}',
      '{"mes":"x","swipe_id":-1}', '{"mes":"x","extra":[]}',
    ];
    for (final (index, source) in invalidSchemas.indexed) {
      expect(() => StChatJsonlCodec.decode(
        utf8.encode('${jsonEncode(_header)}\n$source'),
      ), throwsA(_failure(ChatTransferIssue.malformed, 2)),
        reason: 'invalid schema input index $index');
    }
    expect(() => StChatJsonlCodec.decode(utf8.encode('\n{"chat_metadata":[]}\n{}')),
        throwsA(_failure(ChatTransferIssue.malformed, 2)));
  });

  test('NUL in message text is rejected at its physical line', () {
    expect(() => StChatJsonlCodec.decode(_bytes([{'mes': '合成\u0000正文'}])),
        throwsA(_failure(ChatTransferIssue.malformed, 2)));
  });

  test('empty or header-only documents use unsupported file classification', () {
    for (final source in ['', '\uFEFF\n \n', jsonEncode(_header)]) {
      expect(() => StChatJsonlCodec.decode(utf8.encode(source)),
          throwsA(_failure(ChatTransferIssue.unsupported, null)));
    }
  });

  test('total bytes and raw line bytes are bounded before JSON parsing', () {
    expect(() => StChatJsonlCodec.decode(Uint8List(StChatWireLimits.maxBytes + 1)),
        throwsA(_failure(ChatTransferIssue.tooLarge, null)));
    final prefix = utf8.encode('${jsonEncode(_header)}\n');
    expect(() => StChatJsonlCodec.decode([
      ...prefix, ...List<int>.filled(StChatWireLimits.maxLineBytes + 1, 32),
    ]), throwsA(_failure(ChatTransferIssue.tooLarge, 2)));
  });

  test('physical line limit includes empty lines', () {
    final source = '${jsonEncode(_header)}\n${jsonEncode({'mes': '合成'})}\n'
        '${'\n' * (StChatWireLimits.maxLines - 1)}';
    expect(() => StChatJsonlCodec.decode(utf8.encode(source)),
        throwsA(_failure(ChatTransferIssue.tooLarge, StChatWireLimits.maxLines + 1)));
  });

  test('a raw line at the byte limit can be decoded and re-encoded', () {
    final base = jsonEncode({'mes': 'x', 'unknown': ''});
    final row = {'mes': 'x', 'unknown': 'a' * (StChatWireLimits.maxLineBytes - base.length)};
    final document = StChatJsonlCodec.decode(_bytes([row]));
    expect(document.messages.single.fields, row);
    expect(StChatJsonlCodec.decode(StChatJsonlCodec.encode(document))
        .messages.single.fields, row);
  });

  test('message count accepts its boundary and rejects one more row', () {
    final rows = List<Map<String, Object?>>.filled(
      StChatWireLimits.maxMessages, {'mes': '合成', 'is_system': true},
    );
    expect(StChatJsonlCodec.decode(_bytes(rows)).messages,
        hasLength(StChatWireLimits.maxMessages));
    expect(() => StChatJsonlCodec.decode(_bytes([...rows, {'mes': '超限'}])),
        throwsA(_failure(ChatTransferIssue.tooLarge, StChatWireLimits.maxMessages + 2)));
  });

  test('JSON depth is checked before decoding and ignores escaped text', () {
    final depth = StChatWireLimits.maxDepth;
    final atLimit = '{"mes":"合成","unknown":${'[' * (depth - 1)}0${']' * (depth - 1)}}';
    expect(StChatJsonlCodec.decode(utf8.encode('${jsonEncode(_header)}\n$atLimit'))
        .messages.single.text, '合成');
    final tooDeep = '{"mes":"合成","unknown":${'[' * depth}0${']' * depth}}';
    expect(() => StChatJsonlCodec.decode(utf8.encode('${jsonEncode(_header)}\n$tooDeep')),
        throwsA(_failure(ChatTransferIssue.tooLarge, 2)));
    final escaped = {'mes': '${'["\\]' * (depth + 1)}合成'};
    expect(StChatJsonlCodec.decode(_bytes([escaped])).messages.single.text, escaped['mes']);
  });

  test('text name swipe and collection counts are bounded', () {
    for (final fields in <Map<String, Object?>>[
      {'mes': 'x' * (StChatWireLimits.maxTextLength + 1)},
      {'mes': 'x', 'name': 'n' * (StChatWireLimits.maxNameLength + 1)},
      {'mes': 'x', 'swipes': List.filled(StChatWireLimits.maxSwipes + 1, 's')},
      {'mes': 'x', 'variables': List.filled(StChatWireLimits.maxSwipes + 1, null)},
      {'mes': 'x', 'unknown': List.filled(StChatWireLimits.maxCollectionEntries + 1, 0)},
    ]) {
      expect(() => StChatJsonlCodec.decode(_bytes([fields])),
          throwsA(_failure(ChatTransferIssue.tooLarge, 2)));
    }
  });

  test('encoded UTF8 line limit catches multibyte unknown fields', () {
    final document = StChatDocument(
      header: StChatHeader.fromJson(_header),
      messages: [StChatMessage.fromJson({
        'mes': '合成', 'unknown': '界' * (StChatWireLimits.maxLineBytes ~/ 3 + 1),
      })],
    );
    expect(() => StChatJsonlCodec.encode(document),
        throwsA(_failure(ChatTransferIssue.tooLarge, 2)));
  });

  test('output total byte limit is enforced while encoding many small rows', () {
    final message = StChatMessage.fromJson({'mes': 'x' * 5000});
    final document = StChatDocument(
      header: StChatHeader.fromJson(_header),
      messages: List.filled(StChatWireLimits.maxMessages, message),
    );
    expect(() => StChatJsonlCodec.encode(document), throwsA(
      isA<ChatTransferFailure>().having((failure) => failure.issue, 'issue',
        ChatTransferIssue.tooLarge).having((failure) => failure.lineNumber,
        'lineNumber', isNotNull),
    ));
  });

  test('duplicate keys have the documented last-value policy', () {
    final document = StChatJsonlCodec.decode(utf8.encode(
      '${jsonEncode(_header)}\n{"mes":"synthetic-old","mes":"synthetic-current"}',
    ));
    expect(document.messages.single.text, 'synthetic-current');
    expect(utf8.decode(StChatJsonlCodec.encode(document)),
        isNot(contains('synthetic-old')));
  });
}
