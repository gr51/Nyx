// 管理当前会话书签侧车及失效目标，异步完成不污染切换后的会话。
import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../domain/models/chat_bookmark.dart';
import '../../domain/models/chat_message_part.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/repositories/chat_bookmark_repository.dart';

final class ChatBookmarksViewModel extends ChangeNotifier {
  ChatBookmarksViewModel(this.repository);
  final ChatBookmarkRepository repository;
  ChatSession? _session;
  List<ChatBookmark> bookmarks = const [];
  ChatBookmark? target;
  int navigationRequest = 0;
  bool loading = false;
  bool writing = false;
  bool loadFailed = false;
  String? error;
  ({ChatBookmark bookmark, bool added})? _failedChange;
  int _generation = 0;
  bool _disposed = false;

  String? get sessionId => _session?.id;
  bool get canChange => !_disposed && sessionId != null && !loading && !writing && !loadFailed;
  bool contains(ChatBookmark bookmark) => bookmarks.contains(bookmark);
  bool exists(ChatBookmark bookmark) => bookmark.existsIn(_session);
  String label(ChatBookmark bookmark) {
    if (!exists(bookmark)) return '消息不可用';
    if (bookmark.part == ChatMessagePart.opening) return '开场白';
    final index = _session!.turns.indexWhere((turn) => turn.id == bookmark.turnId);
    return '第 ${index + 1} 回合 · ${bookmark.part == ChatMessagePart.user ? '你' : '角色'}';
  }

  void show(ChatSession? session) {
    if (_disposed) return;
    if (sessionId == session?.id) {
      _session = session;
      if (target != null && !exists(target!)) target = null;
      notifyListeners();
      return;
    }
    _generation++;
    _session = session;
    bookmarks = const [];
    target = null;
    error = null;
    loading = false;
    writing = false;
    loadFailed = false;
    _failedChange = null;
    if (session == null) { notifyListeners(); } else { unawaited(_load()); }
  }

  Future<void> _load() async {
    final id = sessionId;
    if (id == null || loading || writing || _disposed) return;
    final generation = _generation;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final loaded = await repository.load(id);
      if (!_current(generation)) return;
      if (loaded.any((bookmark) => bookmark.sessionId != id)) throw const FormatException('Wrong session');
      bookmarks = List.unmodifiable(loaded);
      loadFailed = false;
    } catch (_) {
      if (!_current(generation)) return;
      loadFailed = true;
      error = '书签读取失败，请重试';
    } finally {
      if (_current(generation)) { loading = false; notifyListeners(); }
    }
  }

  Future<void> set(ChatBookmark bookmark, {required bool added}) async {
    if (!canChange || bookmark.sessionId != sessionId || added && !exists(bookmark)) return;
    final generation = _generation;
    writing = true;
    error = null;
    _failedChange = null;
    notifyListeners();
    try {
      final saved = await repository.set(bookmark, added: added);
      if (!_current(generation)) return;
      if (saved.any((entry) => entry.sessionId != sessionId)) throw const FormatException('Wrong session');
      bookmarks = List.unmodifiable(saved);
      if (target == bookmark && !added) target = null;
    } catch (_) {
      if (!_current(generation)) return;
      _failedChange = (bookmark: bookmark, added: added);
      error = '书签更新失败，请重试';
    } finally {
      if (_current(generation)) { writing = false; notifyListeners(); }
    }
  }

  Future<void> retry() async {
    if (loading || writing || _disposed) return;
    final change = _failedChange;
    if (change == null) return _load();
    if (change.added && !exists(change.bookmark)) {
      _failedChange = null;
      error = '消息不可用，无法添加书签';
      notifyListeners();
      return;
    }
    await set(change.bookmark, added: change.added);
  }

  bool navigate(ChatBookmark bookmark) {
    if (_disposed || !contains(bookmark) || !exists(bookmark)) return false;
    target = bookmark;
    navigationRequest++;
    notifyListeners();
    return true;
  }

  /// 搜索结果跳转：不要求消息已加入书签，只要消息仍存在于当前会话即可定位。
  bool navigateToMessage(ChatBookmark bookmark) {
    if (_disposed || !exists(bookmark)) return false;
    target = bookmark;
    navigationRequest++;
    notifyListeners();
    return true;
  }
  void closeNavigation() {
    if (_disposed || target == null) return;
    target = null;
    notifyListeners();
  }
  bool _current(int generation) => !_disposed && generation == _generation;
  @override
  void dispose() { _disposed = true; _generation++; super.dispose(); }
}
