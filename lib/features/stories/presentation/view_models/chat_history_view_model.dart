// 管理标题角色搜索、稳定置顶及归档视图，不改动会话正文或请求状态。
import '../../domain/models/chat_history_organization.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/repositories/chat_history_repository.dart';

final class ChatHistoryViewModel {
  ChatHistoryViewModel({required this.repository, required this.onChanged});
  final ChatHistoryRepository repository;
  final void Function() onChanged;
  ChatHistoryOrganization _organization = ChatHistoryOrganization();
  Future<void>? _load;
  bool _loaded = false;
  bool _disposed = false;
  bool _saving = false;
  bool loading = false;
  bool loadFailed = false;
  bool saveFailed = false;
  String _query = '';
  bool _archivedView = false;

  String get query => _query;
  bool get archivedView => _archivedView;
  bool get canOrganize => _loaded && !loading && !loadFailed && !_saving && !_disposed;
  bool isPinned(String id) => _organization.isPinned(id);
  bool isArchived(String id) => _organization.isArchived(id);

  void setQuery(String value) {
    if (_disposed || value == _query) return;
    _query = value;
    onChanged();
  }

  void setArchivedView(bool value) {
    if (_disposed || value == _archivedView) return;
    _archivedView = value;
    onChanged();
  }

  List<ChatSession> visibleSessions(Iterable<ChatSession> sessions) {
    final query = _query.trim().toLowerCase();
    final pins = {for (var i = 0; i < _organization.pinnedIds.length; i++) _organization.pinnedIds[i]: i};
    // Missing/deleted IDs remain inert. Never prune on a partial or failed catalog load.
    final visible = sessions.where((session) =>
      isArchived(session.id) == _archivedView && (query.isEmpty ||
      session.title.toLowerCase().contains(query) ||
      session.character.name.toLowerCase().contains(query))).toList();
    visible.sort((first, second) {
      final a = pins[first.id];
      final b = pins[second.id];
      if (a != null || b != null) {
        if (a == null) return 1;
        if (b == null) return -1;
        return a.compareTo(b);
      }
      final byTime = second.updatedAt.compareTo(first.updatedAt);
      return byTime != 0 ? byTime : second.id.compareTo(first.id);
    });
    return List.unmodifiable(visible);
  }

  Future<void> load() {
    if (_disposed || _saving || (_loaded && !loadFailed)) return Future.value();
    if (_load != null) return _load!;
    loading = true;
    loadFailed = false;
    _load = _read();
    onChanged();
    return _load!;
  }

  Future<void> _read() async {
    try {
      final value = await repository.loadOrganization();
      if (_disposed) return;
      _organization = value;
      _loaded = true;
      saveFailed = false;
    } catch (_) {
      if (!_disposed) loadFailed = true;
    } finally {
      _load = null;
      loading = false;
      if (!_disposed) onChanged();
    }
  }

  Future<bool> togglePin(String id) => _save(_organization.togglePin(id));
  Future<bool> toggleArchive(String id) => _save(_organization.toggleArchive(id));

  Future<bool> _save(ChatHistoryOrganization next) async {
    if (!canOrganize) return false;
    _saving = true;
    saveFailed = false;
    onChanged();
    try {
      await repository.saveOrganization(expected: _organization, next: next);
      if (_disposed) return true;
      _organization = next;
      return true;
    } catch (_) {
      if (!_disposed) {
        saveFailed = true;
        _loaded = false;
      }
      return false;
    } finally {
      _saving = false;
      if (!_disposed) onChanged();
    }
  }

  void dispose() => _disposed = true;
}
