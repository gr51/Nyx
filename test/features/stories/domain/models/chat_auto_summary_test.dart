// 验证自动摘要的计数起点、触发判断与会话文档的稀疏兼容编码。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_auto_summary_mapper.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_auto_summary.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';

import '../../../../support/chat_session_storage_fixture.dart';

void main() {
  test('enabling counts only messages after the switch', () {
    final enabled = const ChatAutoSummary().withInterval(10, currentCount: 37);
    expect(enabled.baseCount, 37);
    expect(enabled.isDue(46), isFalse);
    expect(enabled.isDue(47), isTrue);
    // 调整已开启的间隔不重置起点。
    expect(enabled.withInterval(20, currentCount: 45).baseCount, 37);
    final summarized = enabled.withSummarized(47);
    expect(summarized.lastSummaryCount, 47);
    expect(summarized.isDue(56), isFalse);
    // 删除消息到起点以下时从当前条数重新累计，不会立刻触发。
    expect(summarized.isDue(5), isFalse);
    expect(summarized.needsRebase(5), isTrue);
    final rebased = summarized.rebasedTo(5);
    expect(rebased.isDue(14), isFalse);
    expect(rebased.isDue(15), isTrue);
    expect(rebased.lastSummaryCount, 47);
    expect(const ChatAutoSummary().isDue(1000), isFalse);
  });

  test('session document omits the default and round trips settings', () {
    final session = ChatSession.fromSnapshot(storageSnapshot());
    final plain = ChatSessionMapper.encode(session.snapshot());
    expect(plain.containsKey(ChatAutoSummaryMapper.key), isFalse);
    expect(
      ChatSessionMapper.decode(
        utf8.encode(jsonEncode(plain)),
        fileId: session.id,
      ).autoSummary,
      const ChatAutoSummary(),
    );

    session.autoSummary = const ChatAutoSummary(
      interval: 20,
      baseCount: 4,
      lastSummaryCount: 4,
    );
    final doc = ChatSessionMapper.encode(session.snapshot());
    final decoded = ChatSessionMapper.decode(
      utf8.encode(jsonEncode(doc)),
      fileId: session.id,
    );
    expect(decoded.autoSummary, session.autoSummary);
  });

  test('rejects intervals outside the offered choices', () {
    expect(
      () => ChatAutoSummaryMapper.read({
        'interval': 7,
        'baseCount': 0,
        'lastSummaryCount': null,
      }),
      throwsA(anything),
    );
    expect(
      () => ChatAutoSummaryMapper.read({
        'interval': 0,
        'baseCount': null,
        'lastSummaryCount': null,
      }),
      throwsA(anything),
    );
  });
}
