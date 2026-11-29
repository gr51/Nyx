// 验证稳定书签定位不泄漏隐藏正文且异步结果不串入新会话。
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_bookmark.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/repositories/chat_bookmark_repository.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_bookmarks_view_model.dart';
import '../../../../support/chat_message_edit_fixture.dart';

void main() {
  const bookmark = ChatBookmark(sessionId: 'session-edit', part: ChatMessagePart.assistant, turnId: 'turn-edit');
  test('folded target remains folded; hidden and deleted are unavailable', () async {
    final repo = _Bookmarks();
    final model = ChatBookmarksViewModel(repo);
    final session = ChatSession.fromSnapshot(messageEditSnapshot());
    model.show(session);
    await Future<void>.delayed(Duration.zero);
    await model.set(bookmark, added: true);
    expect(model.navigate(bookmark), isTrue);
    session.updateTurn(session.turns.single.id, (turn) => turn.withVisibility(assistant: ChatMessageVisibility.folded));
    model.show(session);
    expect(model.exists(bookmark), isTrue);
    session.updateTurn(session.turns.single.id, (turn) => turn.withVisibility(assistant: ChatMessageVisibility.hidden));
    model.show(session);
    expect(model.target, isNull);
    expect(model.navigate(bookmark), isFalse);
    expect(model.label(bookmark), '消息不可用');
    session.updateTurn(session.turns.single.id, (turn) => turn.withVisibility(assistant: ChatMessageVisibility.deleted));
    expect(model.exists(bookmark), isFalse);
    await model.set(bookmark, added: false);
    expect(model.bookmarks, isEmpty);
    model.dispose();
  });
  test('late sidecar read cannot repopulate closed session', () async {
    final repo = _Bookmarks()..pending = Completer<List<ChatBookmark>>();
    final model = ChatBookmarksViewModel(repo);
    model.show(ChatSession.fromSnapshot(messageEditSnapshot()));
    model.show(null);
    repo.pending!.complete([bookmark]);
    await Future<void>.delayed(Duration.zero);
    expect(model.bookmarks, isEmpty);
    expect(model.sessionId, isNull);
    model.dispose();
  });
}
class _Bookmarks implements ChatBookmarkRepository {
  final rows = <ChatBookmark>[];
  Completer<List<ChatBookmark>>? pending;
  @override
  Future<List<ChatBookmark>> load(String sessionId) async => pending == null ? List.of(rows) : await pending!.future;
  @override
  Future<List<ChatBookmark>> set(ChatBookmark bookmark, {required bool added}) async {
    rows.remove(bookmark);
    if (added) rows.add(bookmark);
    return List.of(rows);
  }
}
