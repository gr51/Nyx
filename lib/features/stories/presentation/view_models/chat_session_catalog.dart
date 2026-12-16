// 加载和管理独立会话目录、选择状态与身份，不读取模型连接或发起生成。

import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/chat_resources/domain/services/character_worldbook.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';

import '../../domain/models/chat_resource_selection.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/repositories/chat_session_repository.dart';

final class ChatSessionCatalog {
  ChatSessionCatalog({required this.repository, required this.onChanged});

  /// The repository identity scopes notifications for out-of-band restores.
  static final _restores =
      Expando<({int generation, Map<String, int> bySessionId})>();

  static void markRestored(
    ChatSessionRepository repository, {
    required String sessionId,
  }) {
    final previous = _restores[repository];
    final generation = (previous?.generation ?? 0) + 1;
    final bySessionId = previous?.bySessionId ?? <String, int>{};
    bySessionId[sessionId] = generation;
    _restores[repository] = (generation: generation, bySessionId: bySessionId);
  }

  final ChatSessionRepository repository;
  final void Function() onChanged;
  final Map<String, ChatSession> _sessions = {};
  bool loading = true;
  bool loadFailed = false;
  bool hasUnreadableRecords = false;
  bool _disposed = false;
  Future<void>? _load;
  Future<bool>? _refreshRestored;
  int _lastAppliedRestoreGeneration = 0;
  ChatSession? current;

  List<ChatSession> get sessions => _sessions.values.toList()
    ..sort((a, b) {
      final byTime = b.updatedAt.compareTo(a.updatedAt);
      return byTime != 0 ? byTime : b.id.compareTo(a.id);
    });
  bool get ready => !loading && !loadFailed;
  ChatSession? find(String id) => _sessions[id];

  void remove(ChatSession session) {
    if (!identical(find(session.id), session)) return;
    _sessions.remove(session.id);
    if (identical(current, session)) current = null;
  }

  String nextId(String prefix) => '$prefix-${newOpaqueId()}';

  Future<void> load() {
    if (_disposed) return Future.value();
    if (_load != null) return _load!;
    if (!loading && !loadFailed) return Future.value();
    loading = true;
    loadFailed = false;
    _load = _read();
    if (!_disposed) onChanged();
    return _load!;
  }

  Future<void> _read() async {
    final generation = _restores[repository]?.generation ?? 0;
    try {
      final result = await repository.loadAll();
      if (_disposed) return;
      // No mutations are allowed until this read completes.
      for (final snapshot in result.sessions) {
        _sessions[snapshot.id] = ChatSession.fromSnapshot(snapshot);
      }
      hasUnreadableRecords = result.hasUnreadableRecords;
      _lastAppliedRestoreGeneration = generation;
    } catch (_) {
      if (!_disposed) loadFailed = true;
    } finally {
      _load = null;
      loading = false;
      if (!_disposed) onChanged();
    }
  }

  /// Merge only newly restored directory entries; existing session owners stay
  /// live, including a dirty or currently selected conversation. [onAdded] may
  /// bind cached presentation dependencies before the new owner is published.
  Future<bool> refreshRestoredSessions({
    required bool Function() canApply,
    void Function(ChatSession session)? onAdded,
  }) {
    if (_disposed || !ready || !canApply()) return Future.value(false);
    final restores = _restores[repository];
    if (restores == null || restores.generation == _lastAppliedRestoreGeneration) {
      return Future.value(true);
    }
    if (_refreshRestored case final pending?) {
      return pending.then(
        (merged) => merged
            ? refreshRestoredSessions(canApply: canApply, onAdded: onAdded)
            : false,
      );
    }

    // Only consider restored IDs missing at read start. An existing session
    // deleted during the read must not be reinserted from an older snapshot.
    final restoredIds = {
      for (final entry in restores.bySessionId.entries)
        if (entry.value > _lastAppliedRestoreGeneration &&
            !_sessions.containsKey(entry.key))
          entry.key,
    };
    if (restoredIds.isEmpty) {
      _lastAppliedRestoreGeneration = restores.generation;
      return Future.value(true);
    }
    final task = _mergeRestoredSessions(
      restores.generation,
      restoredIds,
      canApply,
      onAdded,
    ).whenComplete(() => _refreshRestored = null);
    return _refreshRestored = task;
  }

  Future<bool> _mergeRestoredSessions(
    int generation,
    Set<String> restoredIds,
    bool Function() canApply,
    void Function(ChatSession session)? onAdded,
  ) async {
    try {
      final result = await repository.loadAll();
      if (_disposed || !canApply()) return false;
      for (final snapshot in result.sessions) {
        if (!restoredIds.remove(snapshot.id)) continue;
        _sessions.putIfAbsent(snapshot.id, () {
          final session = ChatSession.fromSnapshot(snapshot);
          onAdded?.call(session);
          return session;
        });
      }
      hasUnreadableRecords = result.hasUnreadableRecords;
      // A partial read can omit a restored record. Leave it eligible for retry.
      final complete = !result.hasUnreadableRecords || restoredIds.isEmpty;
      if (complete) _lastAppliedRestoreGeneration = generation;
      onChanged();
      return complete;
    } catch (_) {
      return false;
    }
  }

  ChatSession? latestFor(CharacterCard character) {
    for (final session in sessions) {
      if (session.character.id == character.id) return session;
    }
    return null;
  }

  ChatSession create(
    CharacterCard character, {
    Iterable<String> characterRegexRuleIds = const [],
    bool publish = true,
  }) {
    final session = ChatSession(
      character,
      id: nextId('session'),
      now: DateTime.now().toUtc(),
      // A new conversation starts with the worldbook its character brought.
      resources: ChatResourceSelection(
        characterWorldbookId: character.hasLorebook
            ? characterWorldbookId(character.id)
            : null,
        regexRuleIds: characterRegexRuleIds,
      ),
    );
    if (publish) publishCreated(session);
    return session;
  }

  /// Admit only after optional asynchronous greeting preparation has completed.
  void publishCreated(ChatSession session) {
    if (_disposed || _sessions.containsKey(session.id)) {
      throw StateError('Unavailable new session');
    }
    _sessions[session.id] = session;
    current = session;
  }

  ChatSession accept(ChatSessionSnapshot snapshot, {required bool select}) {
    if (_sessions.containsKey(snapshot.id)) {
      throw StateError('Duplicate session');
    }
    final session = ChatSession.fromSnapshot(snapshot);
    _sessions[session.id] = session;
    if (select) current = session;
    return session;
  }

  void dispose() {
    _disposed = true;
  }
}
