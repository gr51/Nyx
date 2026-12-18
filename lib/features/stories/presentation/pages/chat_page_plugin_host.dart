// 聊天页原生插件宿主同步、脚本按钮与卡片运行时接入辅助方法。
part of 'chat_page.dart';

extension _ChatPagePluginHost on _ChatPageState {
  Widget _withNativeScriptButtons(Widget panels) {
    final host = _nativePluginHost;
    return StreamBuilder<void>(
      stream: host?.scriptButtonChanges,
      builder: (_, _) {
        final buttons = <Widget>[];
        if (_ready && host != null && host.isCurrent) {
          for (final entry in host.scriptButtons.entries) {
            final plugin = host.registry.contextFor(entry.key);
            if (plugin == null) continue;
            for (final button in entry.value) {
              if (button['visible'] != true) continue;
              final name = button['name']! as String;
              buttons.add(
                OutlinedButton(
                  key: ValueKey(('plugin-script-button', entry.key, name)),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(44, 34),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                  ),
                  onPressed: () async {
                    if (!mounted ||
                        !identical(_nativePluginHost, host) ||
                        !host.isCurrent ||
                        !_ready ||
                        _model?.isCurrentSessionDeleting == true ||
                        !identical(
                          host.registry.contextFor(entry.key),
                          plugin,
                        )) {
                      return;
                    }
                    try {
                      await host.pressButton(plugin, name);
                    } on Object {
                      if (mounted &&
                          identical(_nativePluginHost, host) &&
                          host.isCurrent &&
                          identical(
                            host.registry.contextFor(entry.key),
                            plugin,
                          )) {
                        showNyxNotice(
                          context,
                          NyxStrings.tr(
                            context,
                            '按钮操作未完成，请重试',
                            'Button action did not complete. Please try again.',
                          ),
                          isError: true,
                        );
                      }
                    }
                  },
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 200),
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              );
            }
          }
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (buttons.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                child: SingleChildScrollView(
                  key: const ValueKey('plugin-script-buttons'),
                  scrollDirection: Axis.horizontal,
                  child: Row(spacing: 8, children: buttons),
                ),
              ),
            KeyedSubtree(
              key: const ValueKey('chat-plugin-composer-panels'),
              child: panels,
            ),
          ],
        );
      },
    );
  }

  void _clearNativeRuntimeChanges() {
    unawaited(_nativeRuntimeChanges?.cancel());
    _nativeRuntimeChanges = null;
    _missingCardRuntime = null;
  }

  void _syncPluginExecutionController() {
    final model = _model;
    final packages = widget.pluginPackageRepository;
    final states = widget.pluginStateRepository;
    if (model == null || packages == null || states == null) {
      _pluginExecutionController?.dispose();
      _pluginExecutionController = null;
      return;
    }
    final existing = _pluginExecutionController;
    if (existing == null) {
      _pluginExecutionController = ChatPluginExecutionController(
        model: model,
        packages: packages,
        states: states,
        draft: _draft,
        nativeHost: _nativePluginHost,
      );
    } else {
      existing.updateDependencies(
        packages: packages,
        states: states,
        draft: _draft,
        nativeHost: _nativePluginHost,
      );
    }
  }

  ChatNativePluginHost? _syncNativePluginHost({
    bool forceRecreate = false,
    ChatSession? expectedSession,
    List<ChatNativePluginRegistration>? pluginSnapshot,
    int rehostAttempt = 0,
  }) {
    if (_rebuildingNativePluginHost) return _nativePluginHost;
    final model = _model;
    final session = model?.currentSession;
    final sessionId = session?.id;
    final states = widget.pluginStateRepository;
    final tables = widget.tableRepository;
    final old = _nativePluginHost;
    if (expectedSession != null && !identical(session, expectedSession)) {
      return null;
    }
    if (model != null && pluginSnapshot == null) {
      _sessionContribution?.synchronize();
    }
    nyxPerfTrace('pluginHost.sync', {
      'sessionId': sessionId,
      'ready': _ready,
      'registrations':
          pluginSnapshot?.length ??
          _sessionContribution?.registrations.length ??
          0,
    });
    if (model == null ||
        sessionId == null ||
        states == null ||
        !_ready ||
        model.captureSettings() == null) {
      if (expectedSession != null) return null;
      _clearNativeRuntimeChanges();
      old?.dispose();
      _nativePluginHost = null;
      _sdkCardSurfaceRuntime.updateHost(null);
      _syncPluginExecutionController();
      return null;
    }
    final plugins =
        pluginSnapshot ??
        <ChatNativePluginRegistration>[
          ...?widget.nativePlugins?.call(sessionId),
          ...?_sessionContribution?.registrations,
        ];
    final byId = <String, ChatNativePluginRegistration>{
      for (final registration in plugins)
        registration.release.manifest.id: registration,
    };
    final hostPlugins = pluginSnapshot ?? byId.values.toList(growable: false);
    if (!forceRecreate &&
        old != null &&
        old.sessionId == sessionId &&
        old.isCurrent &&
        listEquals(old.plugins, hostPlugins)) {
      _sdkCardSurfaceRuntime.updateHost(old);
      _syncPluginExecutionController();
      return old;
    }
    _rebuildingNativePluginHost = true;
    try {
      _clearNativeRuntimeChanges();
      _nativePluginHost = null;
      _sdkCardSurfaceRuntime.updateHost(null);
      old?.dispose();
      if (!identical(model.currentSession, session) ||
          model.sessionId != sessionId) {
        _syncPluginExecutionController();
        return null;
      }
      late final ChatNativePluginHost host;
      host = ChatNativePluginHost(
        model: model,
        sessionId: sessionId,
        states: states,
        tables: () => tables,
        context: () => context,
        packages: widget.pluginPackageRepository,
        characters: widget.characterRepository,
        connections: widget.connectionRepository!,
        display: _display,
        regexMatcher: widget.regexMatcher,
        plugins: hostPlugins,
        networkTransport: widget.pluginNetworkTransport,
        interactionService: _pluginInteractions,
        conversationScopeOwnerFactory: widget.conversationScopeOwnerFactory,
        isCurrent: () =>
            mounted && identical(_nativePluginHost, host) && _ready,
      );
      _nativePluginHost = host;
      _sdkCardSurfaceRuntime.updateHost(host);
      _syncPluginExecutionController();
      _nativeRuntimeChanges = host.registry.changes.listen((_) {
        if (!mounted ||
            !identical(_nativePluginHost, host) ||
            !host.isCurrent) {
          return;
        }
        _setState(() {});
        unawaited(
          _attachCardRuntime(host, session!).catchError((Object _) {
            // 启用、替换与撤销可使旧 attach 失效；下次登记变化由新租约重试。
          }),
        );
      });
      unawaited(
        _startNativePluginHost(host, session!, rehostAttempt: rehostAttempt),
      );
      return host;
    } finally {
      _rebuildingNativePluginHost = false;
    }
  }

  /// 启动失败时替换宿主，确保插件激活使用全新的回调租约。
  Future<void> _startNativePluginHost(
    ChatNativePluginHost host,
    ChatSession session, {
    int rehostAttempt = 0,
  }) async {
    bool current() =>
        mounted && identical(_nativePluginHost, host) && host.isCurrent;
    if (!current()) return;
    final startWatch = nyxPerfTraceEnabled ? (Stopwatch()..start()) : null;
    try {
      nyxPerfTrace('pluginHost.start.begin');
      await host.start();
      if (startWatch != null) {
        nyxPerfTrace('pluginHost.start.complete', {
          'ms': startWatch.elapsedMilliseconds,
        });
      }
      if (!current()) return;
      await _attachCardRuntime(host, session);
    } on Object catch (error) {
      if (!mounted || !identical(_nativePluginHost, host) || !host.isCurrent) {
        return;
      }
      if (rehostAttempt >= 2) {
        _appendNativePluginRehostDebug(
          attempt: rehostAttempt + 1,
          reason: error.toString(),
          previousHost: host,
          currentHost: host,
        );
        showNyxNotice(
          context,
          NyxStrings.tr(
            context,
            '无法启动原生插件，请重新打开会话',
            'Could not start native plugin. Please reopen the session.',
          ),
          isError: true,
        );
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!mounted || !identical(_nativePluginHost, host) || !host.isCurrent) {
        return;
      }
      ChatNativePluginHost? replacement;
      try {
        replacement = _syncNativePluginHost(
          forceRecreate: true,
          expectedSession: session,
          pluginSnapshot: host.plugins,
          rehostAttempt: rehostAttempt + 1,
        );
      } on Object catch (rehostError) {
        _syncPluginExecutionController();
        _appendNativePluginRehostDebug(
          attempt: rehostAttempt + 1,
          reason:
              '${error.toString()}; rehost failed: ${rehostError.toString()}',
          previousHost: host,
          currentHost: _nativePluginHost,
        );
        if (mounted && _ready) {
          showNyxNotice(
            context,
            NyxStrings.tr(
              context,
              '无法启动原生插件，请重新打开会话',
              'Could not start native plugin. Please reopen the session.',
            ),
            isError: true,
          );
        }
        return;
      }
      if (replacement == null) {
        if (mounted &&
            _ready &&
            identical(_model?.currentSession, session) &&
            _model?.sessionId == session.id) {
          _appendNativePluginRehostDebug(
            attempt: rehostAttempt + 1,
            reason: error.toString(),
            previousHost: host,
            currentHost: _nativePluginHost,
          );
          showNyxNotice(
            context,
            NyxStrings.tr(
              context,
              '无法启动原生插件，请重新打开会话',
              'Could not start native plugin. Please reopen the session.',
            ),
            isError: true,
          );
        }
        return;
      }
      _appendNativePluginRehostDebug(
        attempt: rehostAttempt + 1,
        reason: error.toString(),
        previousHost: host,
        currentHost: replacement,
      );
    }
  }

  void _appendNativePluginRehostDebug({
    required int attempt,
    required String reason,
    required ChatNativePluginHost previousHost,
    required ChatNativePluginHost? currentHost,
  }) {
    if (!kDebugMode) return;
    final line =
        '${jsonEncode(<String, Object?>{
          'attempt': attempt,
          'reason': reason,
          'hostIdentity': {'previous': identityHashCode(previousHost), 'current': currentHost == null ? null : identityHashCode(currentHost), 'changed': currentHost != null && !identical(previousHost, currentHost)},
        })}\n';
    _nativePluginRehostDebugWrites = _nativePluginRehostDebugWrites.then((
      _,
    ) async {
      try {
        final directory = await getApplicationDocumentsDirectory();
        await File('${directory.path}/nyx-plugin-rehost-debug.json')
            .writeAsString(line, mode: FileMode.append, flush: true);
      } on Object {
        // 调试日志写入失败不影响宿主重试。
      }
    });
  }

  /// 卡片标签 `requires:<插件 ID>` 或运行协议决定接管插件；插件未启用时提示用户启用。
  Future<void> _attachCardRuntime(
    ChatNativePluginHost host,
    ChatSession session,
  ) async {
    final attachWatch = nyxPerfTraceEnabled ? (Stopwatch()..start()) : null;
    nyxPerfTrace('pluginHost.attachCardRuntime.begin');
    final request = chatCardRuntimeRequest(session);
    var missing = await host.attachCardRuntime(request);
    if (attachWatch != null) {
      nyxPerfTrace('pluginHost.attachCardRuntime.first', {
        'ms': attachWatch.elapsedMilliseconds,
        'missing': missing,
      });
    }
    if (missing != null) {
      final activation = _pluginExecutionController?.pendingActivation(missing);
      if (activation != null) {
        final activationWatch = nyxPerfTraceEnabled
            ? (Stopwatch()..start())
            : null;
        await activation;
        if (activationWatch != null) {
          nyxPerfTrace('pluginHost.attachCardRuntime.activationWait', {
            'ms': activationWatch.elapsedMilliseconds,
          });
        }
        if (!mounted ||
            !identical(_nativePluginHost, host) ||
            !host.isCurrent) {
          return;
        }
        missing = await host.attachCardRuntime(request);
      }
    }
    if (attachWatch != null) {
      nyxPerfTrace('pluginHost.attachCardRuntime.complete', {
        'ms': attachWatch.elapsedMilliseconds,
        'missing': missing,
      });
    }
    if (!mounted || !identical(_nativePluginHost, host) || !host.isCurrent) {
      return;
    }
    if (missing == null) {
      _missingCardRuntime = null;
    } else if (_missingCardRuntime != missing) {
      _missingCardRuntime = missing;
      showNyxNotice(
        context,
        NyxStrings.tr(
          context,
          '角色卡高级能力暂不可用，基础聊天仍可继续：$missing',
          'Advanced card features unavailable (basic chat still works): $missing',
        ),
        actionLabel: NyxStrings.tr(context, '启用插件', 'Enable plugin'),
        onAction: () => _openSessionPlugins(requiredPluginId: missing),
        isError: true,
        duration: const Duration(days: 1),
      );
    }
  }

  /// 卡片运行时插件提供的会话级端口；插件未接管、未授权或已释放时为 null。
  ChatCardSessionPort? _cardSessionPort() =>
      _cardSurfacesKey.currentState?.sessionPort;

  PluginSandboxCard? _readSandboxCard() {
    final host = _nativePluginHost;
    final session = _model?.currentSession;
    if (!mounted ||
        host == null ||
        !host.isCurrent ||
        session?.id != host.sessionId) {
      return null;
    }
    return (
      cardId: session!.character.id,
      protocol: session.character.runtimeProtocolId,
    );
  }

  void _onPluginSuggestionSelected(String text, Map<String, Object?> data) {
    final host = _nativePluginHost;
    if (!mounted ||
        host == null ||
        !host.isCurrent ||
        data['sessionId'] != host.sessionId ||
        !_ready ||
        _model?.isCurrentSessionDeleting == true) {
      return;
    }
    final value = _draft.value;
    if (value.composing.isValid && !value.composing.isCollapsed) return;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : value.text.length;
    if (start < 0 || end > value.text.length) return;
    final updated = value.text.replaceRange(start, end, text);
    if (updated.length > ChatNativePluginHost.maxDraftLength) {
      showNyxNotice(
        context,
        NyxStrings.tr(
          context,
          '草稿过长，请先删减内容',
          'Draft is too long. Please shorten it first.',
        ),
        isError: true,
      );
      return;
    }
    _draft.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    _focusDraftWithCursor(start + text.length);
  }

  ChatSession? _readMessageSourceSession() {
    final host = _nativePluginHost;
    return host != null && host.isCurrent ? _model?.currentSession : null;
  }

  Widget _withNativePluginScope(Widget conversation) {
    final host = _nativePluginHost;
    if (host == null) return conversation;
    return PluginSlotScope(
      registry: host.registry,
      readSandboxCard: _readSandboxCard,
      onSuggestionSelected: _onPluginSuggestionSelected,
      child: ChatMessageSourceScope(
        characterRepository: widget.characterRepository,
        readSession: _readMessageSourceSession,
        child: conversation,
      ),
    );
  }
}
