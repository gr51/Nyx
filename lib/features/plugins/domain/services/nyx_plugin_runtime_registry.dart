// 定义 Nyx 原生插件的运行时注册表、沙箱连接与会话层展示请求。
part of 'nyx_plugin_sdk.dart';

/// 插件发起的会话层展示请求，宿主处理后以 [NyxPluginRuntimeRegistry.completePresent] 回复。
final class NyxSessionLayerPresentRequest {
  NyxSessionLayerPresentRequest._(this._entry, this.layerId);

  final _RuntimePlugin _entry;
  final String layerId;
  final _done = Completer<bool>();

  String get pluginId => _entry.release.manifest.id;
}

final class _ScriptSandboxRegistration {
  _ScriptSandboxRegistration(this.runtime, this.protocols, this.owner);

  final NyxScriptSandboxRuntime runtime;
  final Set<String> protocols;
  final Object? owner;
  final connections = <NyxScriptSandboxConnection>{};

  void close() {
    for (final connection in connections.toList()) {
      connection.close();
    }
  }
}

/// 宿主持有的沙箱连接。卡片或承载文档切换时由其所有者同步关闭。
final class NyxScriptSandboxConnection {
  NyxScriptSandboxConnection._(this._entry, this._registration, this.request);

  final _RuntimePlugin _entry;
  final _ScriptSandboxRegistration _registration;
  final NyxScriptSandboxRequest request;
  final _pending = <Completer<void>>{};
  Future<void>? _attaching;
  bool _closed = false;

  String get pluginId => _entry.release.manifest.id;
  bool get isCurrent => !_closed && _entry.access.isCurrent;
  bool get handlesStaticClicks => switch (_registration.runtime) {
    NyxScriptSandboxStaticClicks(:final handlesStaticClicks) =>
      handlesStaticClicks,
    _ => false,
  };
  bool get handlesStaticDocuments => switch (_registration.runtime) {
    NyxScriptSandboxStaticDocuments(:final handlesStaticDocuments) =>
      handlesStaticDocuments,
    _ => false,
  };

  /// 每个连接只挂载一次。挂载失败时关闭连接，由宿主按需重新打开。
  Future<void> attach() async {
    _check();
    await (_attaching ??= Future<void>.microtask(_attach));
    _check();
  }

  Future<void> _attach() async {
    try {
      await _call<void>((request) async {
        await _registration.runtime.attach(request);
      });
    } on Object {
      close();
      rethrow;
    }
  }

  /// 挂载完成后交给当前运行时处理，JSON 输入和回复均复制后跨越边界。
  Future<Object?> sendMessage(
    Map<String, Object?> message, {
    bool Function()? isCurrent,
    Future<void>? revoked,
  }) async {
    _check();
    final input = _peerJson(message) as Map<String, Object?>;
    return _call<Object?>(
      (request) async {
        await attach();
        _entry.access.checkCurrent();
        if (isCurrent?.call() == false) {
          throw const PluginStateException(PluginStateIssue.stale);
        }
        final output = await _registration.runtime.handleMessage(
          request,
          input,
        );
        _entry.access.checkCurrent();
        return _peerJson(output, response: true);
      },
      isCurrent: isCurrent,
      revoked: revoked,
    );
  }

  /// 由展示宿主调用，并绑定当前连接与发起点击的静态帧。
  Future<String?> resolveStaticClick(
    String source, {
    required bool Function() isCurrent,
    Future<void>? revoked,
  }) async {
    final Object runtime = _registration.runtime;
    if (runtime is! NyxScriptSandboxStaticClicks ||
        !runtime.handlesStaticClicks) {
      return null;
    }
    return _call<String?>(
      (request) async => runtime.resolveStaticClick(request, source),
      isCurrent: isCurrent,
      revoked: revoked,
    );
  }

  /// 静态处理使用独立调用租约，不启动卡片文档脚本或后台脚本。
  Future<String?> renderStaticDocument(
    NyxScriptSandboxStaticDocument document, {
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) async {
    final Object runtime = _registration.runtime;
    if (runtime is! NyxScriptSandboxStaticDocuments ||
        !runtime.handlesStaticDocuments) {
      return null;
    }
    return _call<String?>(
      (request) async => runtime.renderStaticDocument(request, document),
      isCurrent: isCurrent,
      revoked: revoked,
    );
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _registration.connections.remove(this);
    for (final call in _pending) {
      if (!call.isCompleted) call.complete();
    }
    _pending.clear();
  }

  void _check() {
    if (!isCurrent) throw const PluginStateException(PluginStateIssue.stale);
    _entry.access._check();
  }

  Future<T> _call<T>(
    Future<T> Function(NyxScriptSandboxRequest request) invoke, {
    bool Function()? isCurrent,
    Future<void>? revoked,
  }) async {
    _check();
    final ended = Completer<void>();
    _pending.add(ended);
    if (revoked != null) {
      unawaited(
        revoked.then((_) {
          if (!ended.isCompleted) ended.complete();
        }),
      );
    }
    bool current() {
      final live = this.isCurrent;
      final closed = ended.isCompleted;
      final pending = _pending.contains(ended);
      final widget = live && !closed && pending
          ? (isCurrent?.call() ?? true)
          : true;
      final ok = live && !closed && pending && widget;
      if (!ok && kDebugMode) {
        debugPrint(
          'NyxImportTrace connection false live=$live closed=$closed '
          'pending=$pending widget=$widget '
          'session=${request.sessionId} sandbox=${request.sandboxId}',
        );
      }
      return ok;
    }

    try {
      if (!current()) throw const PluginStateException(PluginStateIssue.stale);
      final result = await Future.any<T>([
        ended.future.then<T>(
          (_) => throw const PluginStateException(PluginStateIssue.stale),
        ),
        Future<T>.sync(
          () => _entry.host.runWithRequestCurrent(
            current,
            () => invoke(
              NyxScriptSandboxRequest(
                sessionId: request.sessionId,
                cardId: request.cardId,
                protocol: request.protocol,
                sandboxId: request.sandboxId,
                isCurrent: current,
                revoked: ended.future,
              ),
            ),
          ),
        ),
      ]);
      _check();
      if (!current()) throw const PluginStateException(PluginStateIssue.stale);
      return result;
    } finally {
      _pending.remove(ended);
      if (!ended.isCompleted) ended.complete();
    }
  }
}

final class _RuntimePlugin {
  _RuntimePlugin(this.release, this.access, this.applicationScoped);

  final NyxPluginRelease release;
  final NyxPluginAccess access;
  final bool applicationScoped;
  final slots = <String, PluginSlotContribution>{};
  final commands = <String, NyxPluginCommand>{};
  final peerServices = <String, _PeerServiceRegistration>{};
  final runningCommands = <String>{};
  late final NyxPluginHostContext host;
  final promptProcessors = <String, NyxPromptProcessor>{};
  final variableProjections = <String, NyxReplyVariableProjection>{};
  final ruleInterpreters = <String, RuleImportBlockInterpreter>{};
  final hudSources = <String, NativeStatusHudSource>{};
  late final _domainExtensions = PluginDomainExtensionBindings(
    sessionId: access.sessionId,
    isCurrent: () => access.isCurrent && access._active,
  );

  void publishDomainExtensions() => _domainExtensions.synchronize(
    projections: variableProjections,
    interpreters: ruleInterpreters,
    hudSources: hudSources,
  );
  final replyProcessors = <String, NyxReplyProcessor>{};
  final messageRenderers = <String, NyxMessageRenderer>{};
  final sessionLayers = <String, NyxSessionLayer>{};
  final exporters = <String, NyxExporter>{};
  final cardRuntimes = <String, NyxCardRuntime>{};
  final cardRuntimeRegistrations =
      <String, ({Object token, bool handlesWorldbooks, bool handlesRegex})>{};
  final scriptSandboxes = <String, _ScriptSandboxRegistration>{};
  final importers = <String, NyxImporter>{};

  void publishImporter(NyxImporter importer) {
    NyxImporterRegistry.instance.register(
      release.manifest.id,
      importer,
      owner: this,
      applicationScoped: applicationScoped,
    );
  }

  void revoke() {
    if (kDebugMode) {
      debugPrint(
        'NyxImportTrace plugin revoke id=${release.manifest.id} '
        'stack=${StackTrace.current.toString().split('\n').take(8).join(' | ')}',
      );
    }
    NyxImporterRegistry.instance.unregisterPlugin(
      release.manifest.id,
      owner: this,
    );
    importers.clear();
    _domainExtensions.dispose();
    variableProjections.clear();
    ruleInterpreters.clear();
    hudSources.clear();
    host.prompt._revoke();
    access._revoke();
    host.events._revoke();
    for (final service in peerServices.values) {
      service.revoke();
    }
    peerServices.clear();
    slots.clear();
    commands.clear();
    promptProcessors.clear();
    replyProcessors.clear();
    messageRenderers.clear();
    sessionLayers.clear();
    exporters.clear();
    cardRuntimes.clear();
    cardRuntimeRegistrations.clear();
    for (final registration in scriptSandboxes.values) {
      registration.close();
    }
    scriptSandboxes.clear();
  }
}

/// 注册表承载一个运行作用域。启动失败时保留既有运行实例和贡献。
final class NyxPluginRuntimeRegistry {
  NyxPluginRuntimeRegistry({
    required this.sessionId,
    required this._eventBus,
    required this._stateRepository,
    required this._ports,
    required this._startPlugin,
    this._applicationScoped = false,
  }) {
    PluginStateScope(sessionId: sessionId, pluginId: 'nyx', digest: '0' * 64);
  }

  final String sessionId;
  final NyxEventBus _eventBus;
  final PluginSessionStateRepository _stateRepository;
  final NyxPluginHostPorts _ports;
  final NyxPluginEntrypoint _startPlugin;
  final bool _applicationScoped;
  final _changes = StreamController<int>.broadcast();
  final _starting = <_RuntimePlugin>{};
  Map<String, _RuntimePlugin> _active = {};
  bool _changing = false;
  int _coordinationGeneration = 0;
  bool _disposed = false;
  int _revision = 0;
  NyxPluginOverlay? _overlay;
  NyxPluginStageScene? _stage;
  int _stageRevision = 0;
  final _runningActions = <PluginSlotContribution>{};
  final _peerCalls = <String, NyxPluginCallContext>{};
  int _peerServiceSequence = 0;
  int _peerRequestSequence = 0;
  int _sandboxSequence = 0;

  Stream<int> get changes => _changes.stream;

  /// 展示宿主用来重读插件静态文档，订阅仅覆盖当前会话的内容变更。
  Stream<void> get sandboxContentChanges => _eventBus
      .subscribe('*', sessionId: sessionId)
      .where(
        (event) => const {
          'chat.session.changed',
          'conversation.changed',
          'resources.changed',
          'variables.changed',
          'chat.swipe.changed',
          'chat.message.accepted',
          'chat.reply.completed',
          'chat.reply.regenerated',
          'chat.generation.cancelled',
          'chat.message.edited',
          'chat.message.deleted',
          'buttons.pressed',
        }.contains(event.topic),
      )
      .map((_) {});

  int get revision => _revision;
  Set<String> get activePluginIds => Set.unmodifiable(_active.keys);
  NyxPluginOverlay? get overlay => _overlay;
  NyxPluginStageScene? get stage => _stage;

  NyxPluginHostContext? contextFor(String pluginId) => _active[pluginId]?.host;

  NyxSessionLayerPresentRequest? _presentRequest;

  /// 待宿主处理的展示请求；插件未激活或会话层已不在时为 null。
  NyxSessionLayerPresentRequest? get presentRequest {
    final request = _presentRequest;
    if (request == null ||
        !_isActive(request._entry) ||
        !request._entry.sessionLayers.containsKey(request.layerId)) {
      return null;
    }
    return request;
  }

  void _requestPresent(NyxSessionLayerPresentRequest request) {
    final previous = _presentRequest;
    _presentRequest = request;
    if (previous != null) completePresent(previous, false);
    if (_isActive(request._entry)) _notify();
  }

  /// 宿主展示或拒绝后调用；重复调用无效。
  void completePresent(NyxSessionLayerPresentRequest request, bool presented) {
    if (identical(_presentRequest, request)) _presentRequest = null;
    if (!request._done.isCompleted) request._done.complete(presented);
  }

  /// 可信请求装配器按插件命名空间读取；租约撤销会立即移除对应快照。
  Map<String, List<NyxPromptInjection>> get promptInjections =>
      Map.unmodifiable({
        for (final entry in _active.entries)
          entry.key: entry.value.host.prompt._snapshot,
      });

  /// 命令回调始终通过原租约守卫，即使调用方保留旧命令对象也不能执行。
  Map<String, Map<String, NyxPluginCommand>> get commands => Map.unmodifiable({
    for (final entry in _active.entries)
      entry.key: entry.value.host.commands.registered,
  });

  List<NyxRegisteredExtension<T>> _extensions<T>(
    Map<String, T> Function(_RuntimePlugin entry) select,
    int Function(T value) priority,
  ) => sortExtensions([
    for (final entry in _active.values)
      for (final value in select(entry).values)
        NyxRegisteredExtension(
          entry.release.manifest.id,
          value,
          priority(value),
        ),
  ]);

  List<NyxRegisteredExtension<NyxPromptProcessor>> get promptProcessors =>
      _extensions((entry) => entry.promptProcessors, (value) => value.priority);

  List<NyxRegisteredExtension<NyxReplyProcessor>> get replyProcessors =>
      _extensions((entry) => entry.replyProcessors, (value) => value.priority);

  List<NyxRegisteredExtension<NyxMessageRenderer>> get messageRenderers =>
      _extensions((entry) => entry.messageRenderers, (value) => value.priority);

  List<NyxRegisteredExtension<NyxSessionLayer>> get sessionLayers =>
      _extensions((entry) => entry.sessionLayers, (_) => 0);

  List<NyxRegisteredExtension<NyxExporter>> get exporters =>
      _extensions((entry) => entry.exporters, (_) => 0);

  static const _coreOwnedCardProtocol = 'nyxNative';

  List<NyxRegisteredExtension<NyxCardRuntime>> get cardRuntimes =>
      _extensions((entry) => entry.cardRuntimes, (_) => 0);

  /// 判断卡片所需插件：显式 requires 优先，否则查找声明该协议的卡运行时。
  /// 返回 null 表示核心自行处理；所需插件未启用时 runtime 为 null。
  NyxCardRuntimeResolution? cardRuntimeFor(NyxCardRuntimeRequest request) {
    final required = request.requires;
    final candidates = cardRuntimes.toList()
      ..sort((a, b) {
        final surface = (a.value is NyxCardRuntimeSurface ? 0 : 1).compareTo(
          b.value is NyxCardRuntimeSurface ? 0 : 1,
        );
        return surface != 0 ? surface : a.pluginId.compareTo(b.pluginId);
      });
    for (final item in candidates) {
      if (required != null && required.isNotEmpty
          ? item.pluginId == required
          : item.value.protocols.contains(request.protocol)) {
        final registration = _active[item.pluginId]
            ?.cardRuntimeRegistrations[item.value.pluginId];
        // 原生卡协议的世界书与正则语义归核心所有，插件只能为其提供渲染表面。
        final coreOwned = request.protocol == _coreOwnedCardProtocol;
        return NyxCardRuntimeResolution(
          item.pluginId,
          item.value,
          registrationToken: registration?.token,
          handlesWorldbooks:
              !coreOwned && (registration?.handlesWorldbooks ?? false),
          handlesRegex: !coreOwned && (registration?.handlesRegex ?? false),
        );
      }
    }
    return required == null || required.isEmpty
        ? null
        : NyxCardRuntimeResolution(required, null);
  }

  /// 从已激活的注册中选择协议提供者。宿主可为当前卡指定来源插件。
  /// 无匹配返回 null，多个匹配按插件 ID、运行时 ID 升序选取。
  NyxScriptSandboxConnection? openScriptSandbox({
    required String cardId,
    required String protocol,
    String? pluginId,
  }) {
    if (_disposed) throw const PluginStateException(PluginStateIssue.stale);
    final pluginIds = pluginId == null
        ? (_active.keys.toList()..sort())
        : [pluginId];
    for (final id in pluginIds) {
      final entry = _active[id];
      if (entry == null || !entry.access.isCurrent || !entry.access._active) {
        continue;
      }
      final registrations = entry.scriptSandboxes;
      for (final runtimeId in registrations.keys.toList()..sort()) {
        final registration = registrations[runtimeId]!;
        if (!registration.protocols.contains(protocol)) continue;
        final connection = NyxScriptSandboxConnection._(
          entry,
          registration,
          NyxScriptSandboxRequest(
            sessionId: sessionId,
            cardId: cardId,
            protocol: protocol,
            sandboxId: 'sandbox-${++_sandboxSequence}',
          ),
        );
        registration.connections.add(connection);
        return connection;
      }
    }
    return null;
  }

  Future<void> activate(NyxPluginRelease release) => reconcile([
    for (final entry in _active.values)
      if (entry.release.manifest.id != release.manifest.id) entry.release,
    release,
  ]);

  /// 暂停插件时一并暂停直接或间接依赖它的插件。
  Future<void> pause(String pluginId) {
    final removed = {
      pluginId,
      ...dependentPlugins(pluginId, {
        for (final entry in _active.entries)
          entry.key: entry.value.release.dependencies,
      }),
    };
    return reconcile([
      for (final entry in _active.values)
        if (!removed.contains(entry.release.manifest.id)) entry.release,
    ]);
  }

  Future<void> resume(NyxPluginRelease release) => activate(release);

  /// 文档销毁时同步撤销上下文与依赖方，异步协调未完成也不能继续读写。
  void revoke(String pluginId) {
    if (_disposed) return;
    // 同步撤销会使正在等待启动的协调失效，不能重新发布旧 next 快照。
    _coordinationGeneration++;
    final removed = {
      pluginId,
      ...dependentPlugins(pluginId, {
        for (final entry in {..._active.values, ..._starting})
          entry.release.manifest.id: entry.release.dependencies,
      }),
    };
    for (final id in removed) {
      _active.remove(id)?.revoke();
    }
    for (final entry in _starting.toList()) {
      if (removed.contains(entry.release.manifest.id)) entry.revoke();
    }
    _clearStaleOverlay();
    _notify();
  }

  /// 更新依赖时一并重建受影响的运行实例。
  Future<void> reconcile(Iterable<NyxPluginRelease> releases) async {
    if (_disposed || _changing) {
      throw StateError('插件运行时已关闭或正在变更');
    }
    _changing = true;
    final generation = _coordinationGeneration;
    void checkGeneration() {
      if (_disposed || generation != _coordinationGeneration) {
        throw const PluginStateException(PluginStateIssue.stale);
      }
    }

    final next = <String, _RuntimePlugin>{};
    try {
      checkGeneration();
      final ordered = _dependencyOrder(releases);
      checkGeneration();
      for (final release in ordered) {
        final id = release.manifest.id;
        final existing = _active[id];
        final changedDependency = release
            .manifest
            .contributions
            .dependencies
            .keys
            .any((id) => !identical(next[id], _active[id]));
        if (existing != null &&
            identical(existing.release, release) &&
            !changedDependency) {
          next[id] = existing;
          continue;
        }
        final access = NyxPluginAccess._(
          PluginStateScope(
            sessionId: sessionId,
            pluginId: id,
            digest: release.digest,
          ),
        );
        final entry = _RuntimePlugin(release, access, _applicationScoped);
        entry.host = NyxPluginHostContext._(
          release: release,
          access: access,
          runtime: this,
          entry: entry,
        );
        _starting.add(entry);
        await _startPlugin(release, entry.host);
        access._check();
        checkGeneration();
        next[id] = entry;
      }
      checkGeneration();
      for (final entry in next.values) {
        entry.access._check();
      }
      if (next.length != _active.length ||
          next.entries.any(
            (item) => !identical(item.value, _active[item.key]),
          )) {
        final previous = _active;
        _active = next;
        for (final entry in previous.entries.toList().reversed) {
          if (!identical(next[entry.key], entry.value)) entry.value.revoke();
        }
        for (final entry in next.values) {
          final newlyActive = !entry.access._active;
          entry.access._activate();
          entry.publishDomainExtensions();
          if (newlyActive) {
            for (final importer in entry.importers.values) {
              entry.publishImporter(importer);
            }
          }
        }
        _clearStaleOverlay();
        _notify();
      }
    } finally {
      for (final entry in _starting) {
        if (!_isActive(entry)) entry.revoke();
      }
      _starting.clear();
      _changing = false;
    }
  }

  static List<NyxPluginRelease> _dependencyOrder(
    Iterable<NyxPluginRelease> releases,
  ) {
    final byId = <String, NyxPluginRelease>{};
    for (final release in releases) {
      final id = release.manifest.id;
      if (byId.containsKey(id)) {
        throw ArgumentError.value(id, 'releases', '运行列表含重复插件');
      }
      byId[id] = release;
    }
    final ordered = <NyxPluginRelease>[];
    final visiting = <String>{};
    final visited = <String>{};
    void visit(String id) {
      if (visited.contains(id)) return;
      if (!visiting.add(id)) {
        throw PluginPackageException('dependency', '插件运行依赖存在循环：$id');
      }
      final release = byId[id];
      if (release == null) {
        throw PluginPackageException('dependency', '运行列表缺少插件依赖：$id');
      }
      for (final dependency
          in release.manifest.contributions.dependencies.entries) {
        visit(dependency.key);
        if (!acceptsPluginDependencyVersion(
          byId[dependency.key]!.manifest.version,
          dependency.value,
        )) {
          throw PluginPackageException(
            'dependency_version',
            '插件 $id 需要 ${dependency.key} ${dependency.value}',
          );
        }
      }
      visiting.remove(id);
      visited.add(id);
      ordered.add(release);
    }

    for (final id in byId.keys) {
      visit(id);
    }
    return ordered;
  }

  List<PluginSlotContribution> contributionsFor(PluginSlotId slot) {
    final result =
        [
          for (final entry in _active.values)
            for (final item in entry.slots.values)
              if (item.visible && item.slot == slot) item,
        ]..sort((a, b) {
          final priority = b.priority.compareTo(a.priority);
          if (priority != 0) return priority;
          final plugin = a.pluginId.compareTo(b.pluginId);
          return plugin == 0
              ? a.contributionId.compareTo(b.contributionId)
              : plugin;
        });
    return List.unmodifiable(result);
  }

  NyxPluginSettings? settingsFor(PluginSlotContribution item) =>
      item.slot == PluginSlotId.pluginSettings && isCurrent(item)
      ? _active[item.pluginId]!.host.settings
      : null;

  bool isCurrent(PluginSlotContribution item) =>
      item.visible &&
      item.enabled &&
      identical(_active[item.pluginId]?.slots[item.contributionId], item);

  Future<void> runAction(
    PluginSlotContribution item,
    Map<String, Object?> contextData,
  ) async {
    if (!isCurrent(item) || !_runningActions.add(item)) return;
    final entry = _active[item.pluginId]!;
    try {
      entry.access._check();
      final ports = _ports;
      final input = VariableValues(contextData).entries;
      final captured = ports is NyxPluginActionContextPorts
          ? (ports as NyxPluginActionContextPorts).captureActionContext(
              entry.access,
              input,
            )
          : input;
      final snapshot = VariableValues({...captured, 'sessionId': sessionId})
          .entries;
      await entry.access._call(() async => item.onAction?.call(snapshot));
    } finally {
      _runningActions.remove(item);
    }
  }

  bool showOverlay(PluginSlotContribution item) {
    if (!isCurrent(item) || item.slot != PluginSlotId.chatOverlay) return false;
    final kind = NyxPluginOverlayKind.of(item);
    if (kind == NyxPluginOverlayKind.floatingButton) return false;
    if (identical(_overlay?.contribution, item)) return true;
    _overlay = NyxPluginOverlay._(item, kind);
    _notify();
    return true;
  }

  void dismissOverlay(NyxPluginOverlay overlay) {
    if (!identical(_overlay, overlay)) return;
    _overlay = null;
    _notify();
  }

  void _setStage(
    _RuntimePlugin entry, {
    Uint8List? spriteBytes,
    bool hasSprite = false,
    Uint8List? backgroundBytes,
    bool hasBackground = false,
  }) {
    if (!_isActive(entry)) return;
    final pluginId = entry.release.manifest.id;
    final prev = _stage?.pluginId == pluginId ? _stage : null;
    final nextSprite = hasSprite
        ? (spriteBytes != null && spriteBytes.isNotEmpty
              ? Uint8List.fromList(spriteBytes)
              : null)
        : prev?.spriteBytes;
    final nextBackground = hasBackground
        ? (backgroundBytes != null && backgroundBytes.isNotEmpty
              ? Uint8List.fromList(backgroundBytes)
              : null)
        : prev?.backgroundBytes;
    if (nextSprite == null && nextBackground == null) {
      if (_stage != null) {
        _stage = null;
        _notify();
      }
      return;
    }
    _stage = NyxPluginStageScene._(
      pluginId: pluginId,
      revision: ++_stageRevision,
      spriteBytes: nextSprite,
      backgroundBytes: nextBackground,
    );
    _notify();
  }

  bool _clearStage(_RuntimePlugin entry) {
    final current = _stage;
    if (current == null ||
        !_isActive(entry) ||
        current.pluginId != entry.release.manifest.id) {
      return false;
    }
    _stage = null;
    _notify();
    return true;
  }

  bool _isActive(_RuntimePlugin entry) =>
      identical(_active[entry.release.manifest.id], entry);

  void _slotsChanged(_RuntimePlugin entry) {
    if (!_isActive(entry)) return;
    entry.publishDomainExtensions();
    _clearStaleOverlay();
    _notify();
  }

  void _clearStaleOverlay() {
    final open = _overlay;
    if (open != null && !isCurrent(open.contribution)) _overlay = null;
    final stage = _stage;
    if (stage != null && !_active.containsKey(stage.pluginId)) _stage = null;
    final request = _presentRequest;
    if (request != null &&
        (!_isActive(request._entry) ||
            !request._entry.sessionLayers.containsKey(request.layerId))) {
      completePresent(request, false);
    }
  }

  void _notify() {
    if (!_disposed) _changes.add(++_revision);
  }

  void dispose() {
    if (_disposed) return;
    for (final entry in {..._active.values, ..._starting}) {
      entry.revoke();
    }
    _active.clear();
    _overlay = null;
    _stage = null;
    if (_presentRequest case final request?) completePresent(request, false);
    _notify();
    _disposed = true;
    unawaited(_changes.close());
  }
}
