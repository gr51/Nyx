// 验证会话备份复用当前公开映射入口，并整体替换未出现在备份里的书签侧车。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/data/services/session_backup_participant.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';

import '../../../../support/chat_session_storage_fixture.dart';

void main() {
  test('current session bytes survive export and sidecars are removed and rolled back', () async {
    final root = await Directory.systemTemp.createTemp('nyx-session-backup-');
    try {
      final docs = await Directory('${root.path}/documents').create();
      final stage = await Directory('${root.path}/stage').create();
      final snapshot = storageSnapshot(
        turns: [
          ChatTurn.withReplies(
            id: 'turn-multi',
            userText: '合成多候选问题',
            replies: const [
              ChatReply(text: '候选一', status: ChatTurnStatus.complete),
              ChatReply(text: '候选二', status: ChatTurnStatus.complete),
            ],
            selectedReply: 1,
          ),
        ],
      );
      final bytes = ChatSessionMapper.encodeBytes(snapshot);
      expect(ChatSessionMapper.currentVersion, 17);
      final decoded = ChatSessionMapper.decode(
        bytes,
        fileId: snapshot.id,
        recoverInterrupted: false,
      );
      expect(decoded.turns.single.replies.map((reply) => reply.text), ['候选一', '候选二']);
      expect(decoded.turns.single.selectedReply, 1);
      final live = File('${docs.path}/chat-sessions-v1/${snapshot.id}.json');
      await live.parent.create();
      await live.writeAsBytes(bytes);
      final participant = SessionBackupParticipant(docs);
      final result = await participant.collect(stage);
      expect(result.files.single.byteCount, bytes.length);
      await participant.validate(stage);
      final stagedBytes = await File('${stage.path}/chat-sessions-v1/${snapshot.id}.json').readAsBytes();
      final staged = ChatSessionMapper.decode(
        stagedBytes,
        fileId: snapshot.id,
        recoverInterrupted: false,
      );
      expect(staged.turns.single.replies.map((reply) => reply.text), ['候选一', '候选二']);
      expect(staged.turns.single.selectedReply, 1);
      final bookmark = File('${docs.path}/nyx-chat-bookmarks-v1-session-old.json');
      await bookmark.writeAsString('old sidecar removed by whole-section replacement');
      final commit = await participant.publish(stage, Directory('${root.path}/rollback'));
      expect(await bookmark.exists(), isFalse);
      expect(await live.readAsBytes(), bytes);
      await commit.rollback();
      expect(await bookmark.exists(), isTrue);
      expect(await live.readAsBytes(), bytes);
    } finally {
      await root.delete(recursive: true);
    }
  });
}
