// 小手机界面状态：当前 Tab、打开的联系人会话，以及发消息、点赞、评论、发动态和备忘增删操作。
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../domain/models/phone_config.dart';
import '../../domain/models/phone_state.dart';
import '../../domain/services/phone_session.dart';

enum PhoneTab { messages, contacts, moments, notes }

final class PhoneViewModel extends ChangeNotifier {
  PhoneViewModel(this._session) {
    _subscription = _session.changes.listen((_) => notifyListeners());
    unawaited(_session.refreshVariables());
  }

  final PhoneSession _session;
  late final StreamSubscription<PhoneState> _subscription;
  PhoneTab _tab = PhoneTab.messages;
  bool _disposed = false;

  PhoneState get state => _session.state;
  PhoneConfig get config => _session.config;
  PhoneTab get tab => _tab;
  String? get openContactId => _session.openContactId;
  String? get error => _session.lastError;
  int get unread => state.totalUnread;

  Object? boundValue(String? key) =>
      key == null ? null : readVariablePath(_session.variables, key);

  void selectTab(PhoneTab tab) {
    if (_tab == tab) return;
    _tab = tab;
    notifyListeners();
  }

  void openThread(String contactId) {
    _session.openContactId = contactId;
    _run((s) => _session.reducer.markRead(s, contactId));
    notifyListeners();
  }

  void closeThread() {
    if (_session.openContactId == null) return;
    _session.openContactId = null;
    notifyListeners();
  }

  void send(String contactId, String text) =>
      _run((s) => _session.reducer.sendMessage(s, contactId, text));

  void toggleLike(String momentId) =>
      _run((s) => _session.reducer.toggleLike(s, momentId));

  void comment(String momentId, String text) => _run(
    (s) => _session.reducer.comment(s, momentId, config.ownerName, text),
  );

  void postMoment(String text) =>
      _run((s) => _session.reducer.postMoment(s, config.ownerName, text));

  void addNote(String title, String text, {required bool photo}) =>
      _run((s) => _session.reducer.addNote(s, title, text, photo: photo));

  void removeNote(String noteId) =>
      _run((s) => _session.reducer.removeNote(s, noteId));

  void _run(PhoneState Function(PhoneState state) change) {
    if (_session.disposed) return;
    unawaited(_session.update(change).catchError((Object _) {}));
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_subscription.cancel());
    super.dispose();
  }
}
