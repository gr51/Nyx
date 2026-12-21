// 协调插件弹窗通知、表格审阅、会话生成请求与包资产读取。
part of 'chat_native_plugin_host.dart';

extension _ChatNativePluginInteractions on ChatNativePluginHost {
  Future<PluginPopupResult> _hostShowPluginPopup(
    NyxPluginAccess access,
    PluginPopupRequest request, {
    required bool Function() requestCurrent,
    required Future<void> cancelled,
  }) async {
    _require(access, 'ui.render');
    final service = interactionService;
    if (service == null) throw UnsupportedError('宿主未提供插件交互服务');
    bool current() {
      _check(access);
      return requestCurrent();
    }

    final result = await service.popup(
      request,
      owner: access,
      isCurrent: current,
      cancelled: Future.any<void>([access.revoked, cancelled]),
    );
    _check(access);
    if (!requestCurrent()) throw const PluginInteractionCancelled();
    return result;
  }

  Future<String> _hostShowPluginNotice(
    NyxPluginAccess access,
    PluginNoticeRequest request, {
    required bool Function() requestCurrent,
    required Future<void> cancelled,
  }) async {
    _require(access, 'ui.render');
    final service = interactionService;
    if (service == null) throw UnsupportedError('宿主未提供插件交互服务');
    final id = await service.notify(
      request,
      owner: access,
      isCurrent: () {
        _check(access);
        return requestCurrent();
      },
      cancelled: Future.any<void>([access.revoked, cancelled]),
    );
    _check(access);
    if (!requestCurrent()) throw const PluginInteractionCancelled();
    return id;
  }

  Future<void> _hostClearPluginNotices(NyxPluginAccess access, {String? id}) async {
    _require(access, 'ui.render');
    final service = interactionService;
    if (service == null) throw UnsupportedError('宿主未提供插件交互服务');
    await service.clearNotices(owner: access, id: id);
    _check(access);
  }

  Future<TableDocument?> _hostTableSnapshot(NyxPluginAccess access, String table) {
    _require(access, 'tables.read');
    return _tableService.snapshot(_tableContext(access), table);
  }

  Future<List<Map<String, Object?>>> _hostReadTable(
    NyxPluginAccess access,
    String table,
  ) {
    _require(access, 'tables.read');
    return _tableService.read(_tableContext(access), table);
  }

  Future<void> _hostReplaceTable(
    NyxPluginAccess access,
    String table,
    List<Map<String, Object?>> rows,
  ) {
    _require(access, 'tables.write');
    return _tableService.replace(_tableContext(access), table, rows);
  }

  Future<void> _hostOpenTables(NyxPluginAccess access) {
    _require(access, 'tables.read');
    return _tableService.open(_tableContext(access));
  }

  Future<TableDocument?> _hostReviewTableDraft(
    NyxPluginAccess access,
    TableExtractionDraft draft,
  ) => _tableService.review(_tableContext(access), draft);

  Future<T?> _present<T>(
    NyxPluginAccess access,
    Route<T> route, {
    Future<void>? cancelled,
  }) async {
    _check(access);
    final navigator = Navigator.of(_context());
    bool finished = false;
    void close() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!finished && navigator.mounted && route.isActive) {
          navigator.removeRoute(route);
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }

    _closeRoutes.add(close);
    final revoked = access.revoked.asStream().listen((_) => close());
    final cancellation = cancelled?.asStream().listen((_) => close());
    try {
      final result = await navigator.push(route);
      _check(access);
      return result;
    } finally {
      finished = true;
      _closeRoutes.remove(close);
      // 取消只清理监听，同步生效；等待其返回会把浮层结果拖到订阅所在的
      // 根 zone，阻塞 fake async 中等待结果的调用方。
      unawaited(revoked.cancel());
      unawaited(cancellation?.cancel());
    }
  }

  Future<String?> _hostGenerate(NyxPluginAccess access, String prompt) =>
      _hostRequestSession(access, prompt);

  Future<String?> _hostRequestSession(
    NyxPluginAccess access,
    String prompt, {
    int? maxChatHistory,
  }) async {
    _require(access, 'chat.generate');
    final lease = _openGeneration(access);
    try {
      final authorization = await _authorizeGeneration(
        access,
        token: lease.token,
        revision: lease.revision,
        requestCurrent: () => lease.isCurrent,
        confirm: () async =>
            await _present<bool>(
              access,
              DialogRoute<bool>(
                context: _context(),
                builder: (context) => AlertDialog(
                  title: const Text('允许本次生成？'),
                  content: SingleChildScrollView(
                    child: Text('仅发送以下提示词：\n\n$prompt'),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('生成'),
                    ),
                  ],
                ),
              ),
              cancelled: lease.cancelled,
            ) ==
            true,
      );
      lease.authorization = authorization;
      lease.requireCurrent();
      final grant = model.currentSession!.pluginGrants
          .where(
            (grant) =>
                grant.id == access.pluginId && grant.digest == access.digest,
          )
          .firstOrNull;
      lease.started = true;
      final operation = grant == null
          ? null
          : model.startPluginGeneration(
              authorization: authorization,
              token: lease.token,
              grant: grant,
              expectedRevision: lease.revision,
              input: prompt,
              maxChatHistory: maxChatHistory,
              isRendererCurrent: () => authorization.isCurrent,
            );
      if (operation == null) throw StateError('当前会话暂时无法生成');
      lease.cancelOperation = operation.cancel;
      lease.check();
      final result = await operation.result;
      lease.requireCurrent();
      if (!authorization.isCurrent) {
        throw const PluginGenerationPolicyException(
          PluginGenerationPolicyIssue.stale,
        );
      }
      return result;
    } on PluginGenerationPolicyException catch (error) {
      if (error.issue == PluginGenerationPolicyIssue.declined) return null;
      rethrow;
    } finally {
      lease.dispose();
    }
  }

  Future<List<int>> _hostReadAsset(
    NyxPluginAccess access,
    String relativePath,
  ) async {
    _check(access);
    final scriptAsset = _scriptBindings[access.pluginId]?.readAsset;
    if (scriptAsset != null) {
      final bytes = await scriptAsset(relativePath);
      _check(access);
      return List<int>.unmodifiable(bytes);
    }
    final repository = packages;
    if (repository == null) throw UnsupportedError('宿主未提供插件资产仓库');
    final bytes = await repository.readFile(
      access.pluginId,
      access.digest,
      relativePath,
    );
    _check(access);
    return bytes;
  }
}

mixin _ChatNativePluginInteractionPortsMixin on _ChatNativePluginHostBase {
  ChatNativePluginHost get _h => this as ChatNativePluginHost;

  Future<PluginPopupResult> showPluginPopup(
    NyxPluginAccess access,
    PluginPopupRequest request, {
    required bool Function() requestCurrent,
    required Future<void> cancelled,
  }) => _h._hostShowPluginPopup(
    access,
    request,
    requestCurrent: requestCurrent,
    cancelled: cancelled,
  );

  Future<String> showPluginNotice(
    NyxPluginAccess access,
    PluginNoticeRequest request, {
    required bool Function() requestCurrent,
    required Future<void> cancelled,
  }) => _h._hostShowPluginNotice(
    access,
    request,
    requestCurrent: requestCurrent,
    cancelled: cancelled,
  );

  Future<void> clearPluginNotices(NyxPluginAccess access, {String? id}) =>
      _h._hostClearPluginNotices(access, id: id);

  Future<TableDocument?> tableSnapshot(NyxPluginAccess access, String table) =>
      _h._hostTableSnapshot(access, table);

  Future<List<Map<String, Object?>>> readTable(
    NyxPluginAccess access,
    String table,
  ) => _h._hostReadTable(access, table);

  Future<void> replaceTable(
    NyxPluginAccess access,
    String table,
    List<Map<String, Object?>> rows,
  ) => _h._hostReplaceTable(access, table, rows);

  Future<void> openTables(NyxPluginAccess access) => _h._hostOpenTables(access);

  Future<TableDocument?> reviewTableDraft(
    NyxPluginAccess access,
    TableExtractionDraft draft,
  ) => _h._hostReviewTableDraft(access, draft);

  Future<String?> generate(NyxPluginAccess access, String prompt) =>
      _h._hostGenerate(access, prompt);

  Future<String?> requestSession(
    NyxPluginAccess access,
    String prompt, {
    int? maxChatHistory,
  }) => _h._hostRequestSession(access, prompt, maxChatHistory: maxChatHistory);

  Future<List<int>> readAsset(NyxPluginAccess access, String relativePath) =>
      _h._hostReadAsset(access, relativePath);
}
