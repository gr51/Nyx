// 覆盖 JSONL 候选窗口到源索引的精确映射，并拒绝删除或重排的歧义操作。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/models/st_chat_document.dart';
import 'package:nyx/features/stories/data/services/st_chat_candidate_window.dart';
import 'package:nyx/features/stories/domain/models/chat_transfer_failure.dart';

void main() {
  test('128 duplicate candidates map by source indices independent of body', () {
    final window = StChatCandidateWindow.fromRow(StChatMessage.fromJson({
      'mes': 'same', 'swipes': List.filled(128, 'same'), 'swipe_id': 100,
      'variables': List.generate(128, (index) => {'source': index}),
    }));
    expect(window.sourceCount, 128);
    expect(window.sourceIndices, List.generate(16, (index) => index + 85));
    expect(window.selected, 15);
    expect(window.sourceIndex(0), 85);
    expect(window.sourceIndex(15), 100);
    expect(window.windowIndex(85), 0);
    expect(window.windowIndex(100), 15);
    expect(window.windowIndex(84), isNull);
    expect(window.windowIndex(101), isNull);
    expect(window.sourceIndex(-1), isNull);
    expect(window.sourceIndex(16), isNull);
    expect(window.variables[0], {'source': 85});
    expect(() => window.sourceIndices.clear(), throwsUnsupportedError);
  });

  test('deleted and reordered positional handles fail even for identical text', () {
    final window = StChatCandidateWindow.fromRow(StChatMessage.fromJson({
      'mes': 'same', 'swipes': ['same', 'same', 'same'], 'swipe_id': 2,
    }));
    window.requireUnchangedOrder([0, 1, 2]);
    for (final order in [[0, 2], [1, 0, 2], [0, 1, 1], [0, 1, 2, 3]]) {
      expect(() => window.requireUnchangedOrder(order), throwsA(
        isA<ChatTransferFailure>().having((failure) => failure.issue,
          'issue', ChatTransferIssue.unsupported),
      ));
    }
  });

  test('synthetic mes-only slots do not claim an existing source candidate', () {
    final window = StChatCandidateWindow.fromRow(StChatMessage.fromJson({
      'mes': 'synthetic', 'swipes': [], 'swipe_id': 3,
    }));
    expect(window.hasSourceSelection, isFalse);
    expect(window.sourceCount, 0);
    expect(window.texts, ['synthetic']);
    expect(window.sourceIndex(0), isNull);
    expect(window.windowIndex(3), isNull);
    expect(window.mappedSourceIndex(0), 3);
    expect(window.mappedWindowIndex(3), 0);
  });
}
