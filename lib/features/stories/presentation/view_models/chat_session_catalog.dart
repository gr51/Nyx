// 加载和管理独立会话目录、选择状态与身份，不读取模型连接或发起生成。
import 'dart:math';

import 'package:nyx/features/library/domain/models/character_card.dart';

import '../../domain/models/chat_session.dart';
import '../../domain/repositories/chat_session_repository.dart';

final class ChatSessionCatalog {
  ChatSessionCatalog({required this.repository, required this.onChanged});

  final ChatSessionRepository repository;
  final void Function() onChanged;
  final Map<String, ChatSession> _sessions = {};
  final _random = Random.secure();
  bool loading = true;
  bool loadFailed = false;
  bool hasUnreadableRecords = false;
  bool _disposed = false;
  Future<void>? _load;
  ChatSession? current;

  List<ChatSession> get sessions => _sessions.values.toList()
    ..sort((a, b) {
      final byTime = b.updatedAt.compareTo(a.updatedAt);
      return byTime != 0 ? byTime : b.id.compareTo(a.id);
    });
  bool get ready => !loading && !loadFailed;
  ChatSession? find(String id) => _sessions[id];

  String nextId(String prefix) =>
      '$prefix-${List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';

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
    try {
      final result = await repository.loadAll();
      if (_disposed) return;
      // No mutations are allowed until this read completes.
      for (final snapshot in result.sessions) {
        _sessions[snapshot.id] = ChatSession.fromSnapshot(snapshot);
      }
      hasUnreadableRecords = result.hasUnreadableRecords;
    } catch (_) {
      if (!_disposed) loadFailed = true;
    } finally {
      _load = null;
      loading = false;
      if (!_disposed) onChanged();
    }
  }

  ChatSession? latestFor(CharacterCard character) {
    for (final session in sessions) {
      if (session.character.id == character.id) return session;
    }
    return null;
  }

  ChatSession create(CharacterCard character) {
    final session = ChatSession(
      character,
      id: nextId('session'),
      now: DateTime.now().toUtc(),
    );
    _sessions[session.id] = session;
    current = session;
    return session;
  }

  void dispose() {
    _disposed = true;
  }
}
