// 验证列表整理不改正文、缺失会话不复活及冲突后的显式重载。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/domain/models/chat_history_organization.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/repositories/chat_history_repository.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_history_view_model.dart';
import '../../../../support/chat_message_edit_fixture.dart';

void main() {
  test('organization preserves session revision and missing IDs remain inert', () async {
    final repo = _Repository();
    final model = ChatHistoryViewModel(repository: repo, onChanged: () {});
    final session = ChatSession.fromSnapshot(messageEditSnapshot());
    final revision = session.revision;
    await model.load();
    await model.togglePin(session.id);
    await model.togglePin('missing');
    expect(model.visibleSessions([session]), [session]);
    expect(model.visibleSessions([]), isEmpty);
    await model.toggleArchive(session.id);
    expect(model.visibleSessions([session]), isEmpty);
    model.setArchivedView(true);
    expect(model.visibleSessions([session]), [session]);
    expect(session.revision, revision);
    model.dispose();
  });

  test('failed write retains old view and requires reload', () async {
    final repo = _Repository();
    final model = ChatHistoryViewModel(repository: repo, onChanged: () {});
    await model.load();
    repo.fail = true;
    expect(await model.togglePin('session-edit'), isFalse);
    expect(model.isPinned('session-edit'), isFalse);
    expect(model.canOrganize, isFalse);
    repo.fail = false;
    await model.load();
    expect(model.canOrganize, isTrue);
    model.dispose();
  });
}

class _Repository implements ChatHistoryRepository {
  ChatHistoryOrganization value = ChatHistoryOrganization();
  bool fail = false;
  @override
  Future<ChatHistoryOrganization> loadOrganization() async => value;
  @override
  Future<void> saveOrganization({required ChatHistoryOrganization expected,
      required ChatHistoryOrganization next}) async {
    if (fail || !identical(expected, value)) throw StateError('conflict');
    value = next;
  }
}
