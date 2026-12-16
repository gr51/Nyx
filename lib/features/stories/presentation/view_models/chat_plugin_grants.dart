// 为会话持有已落盘授权基线，初始化默认快照并监听安装撤销。
part of 'chat_view_model.dart';

final class _ChatPluginGrantsOwner {
  _ChatPluginGrantsOwner(this.model);

  final ChatViewModel model;
  PluginInstallationRepository? _repository;
  final _saved = <String, List<ChatPluginGrant>>{};
  final _initial =
      <String, ({int revision, List<ChatPluginGrant> grants})>{};

  void attach(PluginPackageRepository? packages) {
    final next = packages is PluginInstallationRepository ? packages : null;
    if (identical(next, _repository)) return;
    _repository?.removeListener(_onInstallationsChanged);
    _repository = next;
    next?.addListener(_onInstallationsChanged);
    if (next != null) {
      for (final session in model.sessions) {
        migrateBundledIfNeeded(session);
      }
    }
  }

  void _onInstallationsChanged() {
    for (final session in model.sessions) {
      migrateBundledIfNeeded(session);
    }
    model._notify();
  }

  /// 预装插件升级导致旧摘要从保留表移除时，将会话授权同步到当前预装版本并随下次落盘持久化。
  bool migrateBundledIfNeeded(ChatSession session) {
    final repository = _repository;
    if (repository == null || session.pluginGrants.isEmpty) return false;
    final migrated = ChatPluginAuthorization.migrateBundledGrants(
      session.pluginGrants,
      repository,
    );
    if (listEquals(session.pluginGrants, migrated)) return false;
    session.pluginGrants = migrated;
    if (session.savedRevision > 0) {
      _saved[session.id] = migrated;
    }
    session.changed(DateTime.now().toUtc());
    return true;
  }

  List<ChatPluginGrant> remember(ChatSession session) {
    final pending = _initial[session.id];
    if (pending != null && session.savedRevision >= pending.revision) {
      _saved[session.id] = pending.grants;
      _initial.remove(session.id);
    }
    final baseline = _saved.putIfAbsent(
      session.id,
      () => session.savedRevision > 0
          ? List.unmodifiable(session.pluginGrants)
          : const [],
    );
    if (migrateBundledIfNeeded(session)) {
      return _saved[session.id] ?? baseline;
    }
    return baseline;
  }

  void beginInitialSave(ChatSession session) {
    _saved[session.id] = const [];
    _initial[session.id] = (
      revision: session.revision,
      grants: List.unmodifiable(session.pluginGrants),
    );
  }

  void didSave(ChatSession session, List<ChatPluginGrant> grants) {
    _initial.remove(session.id);
    _saved[session.id] = List.unmodifiable(grants);
  }

  bool isActive(ChatSession session, ChatPluginGrant grant) {
    final saved = remember(session);
    if (!session.pluginGrants.contains(grant) || !saved.contains(grant)) {
      return false;
    }
    if (grant.id == 'nyx-card-rules') {
      return grant.capabilities.length == 1 &&
          grant.capabilities.contains('card.rules');
    }
    if (grant.id.startsWith('nyx-card-script-')) {
      return true;
    }
    final repository = _repository;
    return repository == null ||
        ChatPluginAuthorization.fromRepository(
          session.pluginGrants,
          repository,
        ).allows(grant);
  }

  Future<List<ChatPluginGrant>?> defaults(bool Function() isCurrent) async {
    final repository = _repository;
    if (repository == null) return const [];
    try {
      await repository.listInstalled();
      if (!isCurrent() || !identical(repository, _repository)) return null;
      final installations = List<PluginInstallation>.unmodifiable(
        repository.enabledInstallations,
      );
      final candidates = [
        for (final installation in installations)
          ChatPluginAuthorization.grantFor(installation),
      ];
      final resolved = ChatPluginAuthorization.fromRepository(
        candidates,
        repository,
      );
      List<ChatPluginGrant>? selected;
      if (candidates.length <= ChatPluginGrant.maxPerSession &&
          resolved.issues.isEmpty) {
        selected = candidates;
      } else {
        final select = model._selectDefaultPlugins;
        if (select == null) {
          model.characterSelectionError = '默认插件需要选择，请先在工坊调整启用项后重试。';
          model._notify();
          return null;
        }
        selected = await select(installations);
      }
      if (selected == null ||
          !isCurrent() ||
          !identical(repository, _repository)) {
        return null;
      }
      final next = ChatPluginGrant.validated(selected);
      if (!next.every(candidates.contains) ||
          ChatPluginAuthorization.fromRepository(next, repository)
              .issues.isNotEmpty) {
        throw const FormatException('Default plugin selection is unavailable');
      }
      return next;
    } on Object {
      if (isCurrent()) {
        model.characterSelectionError = '无法读取默认插件，请检查工坊插件后重试。';
        model._notify();
      }
      return null;
    }
  }

  void dispose() {
    _repository?.removeListener(_onInstallationsChanged);
    _repository = null;
    _saved.clear();
    _initial.clear();
  }
}
