// 缓存当前会话的插件生成策略，并通过受保护保存发布档位变更。
part of 'chat_view_model.dart';

final class _ChatPluginGenerationPolicyOwner {
  _ChatPluginGenerationPolicyOwner(this.model);

  final ChatViewModel model;
  ChatSession? _session;
  int? _epoch;
  PluginSessionPolicy? _snapshot;
  bool _saving = false;

  PluginSessionPolicy? get policy {
    final token = model.captureSettings();
    final session = model.currentSession;
    if (_saving || model._disposeStarted || token == null || session == null) {
      _snapshot = null;
      return null;
    }
    if (!identical(_session, session) ||
        _epoch != token.epoch ||
        _snapshot?.generationMode != session.pluginGenerationMode) {
      _session = session;
      _epoch = token.epoch;
      _snapshot = PluginSessionPolicy(
        sessionId: session.id,
        generationMode: session.pluginGenerationMode,
      );
    }
    return _snapshot;
  }

  Future<bool> setMode(
    ChatSessionSettingsToken token,
    PluginGenerationMode mode, {
    required PluginGenerationMode expected,
  }) async {
    if (!model.canChangePluginGenerationMode ||
        !model.isSettingsCurrent(token)) {
      return false;
    }
    final session = model.currentSession!;
    if (session.pluginGenerationMode != expected) return false;
    model._savingSessionSettings = true;
    try {
      if (mode == expected) {
        final saved = await model._trackWrite(model._persistence.save(session));
        return saved && model.isSettingsCurrent(token);
      }
      _saving = true;
      _snapshot = null;
      model._notify();
      final revision = session.revision;
      final candidate = ChatSession.fromSnapshot(session.snapshot());
      candidate.pluginGenerationMode = mode;
      candidate.changed(DateTime.now().toUtc());
      final snapshot = candidate.snapshot();
      bool ownsRevision() =>
          !model._retiredAfterRestore &&
          identical(model._catalog.find(token.sessionId), session) &&
          session.revision == revision;
      bool current() =>
          !model._disposeStarted &&
          model.isSettingsCurrent(token) &&
          identical(model.currentSession, session) &&
          session.pluginGenerationMode == expected &&
          ownsRevision();
      final saved = await model._trackWrite(
        model._persistence.saveGuarded(
          session,
          snapshot,
          expectedRevision: revision,
          isCurrent: current,
        ),
      );
      final active = current();
      if (saved && ownsRevision()) {
        session.pluginGenerationMode = mode;
        session.revision = snapshot.revision;
        session.updatedAt = snapshot.updatedAt;
        session.savedRevision = snapshot.revision;
        session.saveFailed = false;
      }
      return saved && active;
    } finally {
      _saving = false;
      model._savingSessionSettings = false;
      model._notify();
    }
  }
}
