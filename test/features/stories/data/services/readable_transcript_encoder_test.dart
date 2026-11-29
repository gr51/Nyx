// 验证可读导出仅取当前可见原文，并保留单边与未完成状态。
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/readable_transcript_encoder.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/models/readable_transcript_format.dart';
import '../../../../support/chat_session_storage_fixture.dart';

void main() {
  test('hidden deleted and draft excluded, literal markup and macros remain', () {
    final session = ChatSession.fromSnapshot(storageSnapshot())..opening = 'raw {{char}} <div>'
      ..draft = 'private draft';
    session.updateTurn(session.turns.single.id, (_) => const ChatTurn(id: 'turn-one', userText: 'hidden secret',
      assistantText: '```\nvisible raw\n```', status: ChatTurnStatus.stopped,
      userVisibility: ChatMessageVisibility.hidden, assistantVisibility: ChatMessageVisibility.folded));
    for (final format in ReadableTranscriptFormat.values) {
      final text = utf8.decode(ReadableTranscriptEncoder.encode(session.snapshot(), format));
      expect(text, contains('raw {{char}} <div>'));
      expect(text, contains('visible raw'));
      expect(text, contains('已停止'));
      expect(text, isNot(contains('hidden secret')));
      expect(text, isNot(contains('private draft')));
      if (format == ReadableTranscriptFormat.markdown) expect(text, contains('````text'));
    }
  });
}
