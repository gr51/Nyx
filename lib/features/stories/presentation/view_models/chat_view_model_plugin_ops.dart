// 协调插件与卡片的共享变量读写、资源覆盖、流式生成、辅助生成与人设写回。
part of 'chat_view_model.dart';

extension ChatViewModelPluginOps on ChatViewModel {
  Future<Map<String, Object?>> readVariableScope(NyxVariableScope scope) async {
    final session = currentSession;
    if (session == null) throw StateError('当前没有聊天会话');
    final VariableSnapshot snapshot;
    final VariableAddress address;
    switch (scope) {
      case NyxVariableScope.global:
        final global = _variables.reader.global;
        if (global == null) throw StateError('当前聊天未提供全局变量持久化仓库');
        snapshot = await global.load();
        address = VariableAddress.global();
      case NyxVariableScope.character:
        final characters = _variables.reader.characters;
        final character = session.promptCharacter;
        if (characters == null || !character.isLibraryManaged) {
          throw StateError('当前角色没有变量持久化仓库');
        }
        final owner = await characters.openVariableOwner(character.id);
        snapshot = await owner.load();
        address = VariableAddress.character(character.id);
      default:
        throw ArgumentError.value(scope, 'scope', '不是共享变量作用域');
    }
    if (!identical(currentSession, session)) throw StateError('当前会话身份已失效');
    return snapshot.values[address]?.entries ?? const {};
  }

  /// 冻结整表替换参数，并与函数式更新共用原文档的 CAS 边界。
  Future<int?> replaceSharedPluginVariableScope(
    String sessionId,
    NyxVariableScope scope,
    Map<String, Object?> values, {
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) {
    final safe = VariableValues(values).entries;
    return mutateSharedPluginVariableScope(
      sessionId,
      scope,
      (_) => safe,
      isCurrent: isCurrent,
      revoked: revoked,
    );
  }

  /// 基于同一份快照同步变换并提交 CAS；冲突时拒绝，不重放回调。
  Future<int?> mutateSharedPluginVariableScope(
    String sessionId,
    NyxVariableScope scope,
    Map<String, Object?> Function(Map<String, Object?> current) mutate, {
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) async {
    final session = currentSession;
    final token = captureSettings();
    if (session == null ||
        token == null ||
        session.id != sessionId ||
        !canManageSession(sessionId) ||
        !isCurrent()) {
      throw StateError('当前会话身份已失效');
    }
    final global = _variables.reader.global;
    if (global == null) throw StateError('当前聊天未提供共享变量持久化仓库');
    final lease = VariableWriteLease();
    bool valid() =>
        isCurrent() &&
        isSettingsCurrent(token) &&
        identical(currentSession, session) &&
        canManageSession(sessionId);
    void checkLease() {
      if (!valid()) lease.revoke();
    }

    void requireLease() {
      checkLease();
      if (!lease.isActive) throw StateError('当前会话身份已失效');
    }

    VariableValues transform(
      VariableSnapshot snapshot,
      VariableAddress address,
    ) {
      requireLease();
      Object? copy(Object? value) => switch (value) {
        Map<String, Object?>() => {
          for (final entry in value.entries) entry.key: copy(entry.value),
        },
        List<Object?>() => value.map(copy).toList(),
        _ => value,
      };
      final entries = snapshot.values[address]?.entries ?? const {};
      final current = <String, Object?>{
        for (final entry in entries.entries) entry.key: copy(entry.value),
      };
      final result = VariableValues(mutate(current));
      requireLease();
      return result;
    }

    addListener(checkLease);
    unawaited(revoked.then((_) => lease.revoke()));
    int? committedRevision;
    try {
      if (scope == NyxVariableScope.global) {
        final snapshot = await global.load();
        final address = VariableAddress.global();
        final operation = VariableWriteOperation.issue(
          expectedRevision: snapshot.revision,
          address: address,
          values: transform(snapshot, address),
        );
        final revision = committedRevision = await _trackWrite(
          global.writeLeased(
            expectedRevision: snapshot.revision,
            operation: operation,
            lease: lease,
          ),
        );
        if (revision == null) throw StateError('全局变量已变化，请重试');
      } else if (scope == NyxVariableScope.character) {
        final repository = _variables.reader.characters;
        final character = session.promptCharacter;
        if (repository == null || !character.isLibraryManaged) {
          throw StateError('当前角色没有变量持久化仓库');
        }
        final binding = await VariableWriteAdapter.open(
          global: global,
          characterId: character.id,
          chatId: sessionId,
          lease: lease,
          characterOwner: await repository.openVariableOwner(character.id),
        );
        final address = VariableAddress.character(character.id);
        final operation = VariableWriteOperation.issue(
          expectedRevision: binding.snapshot.revision,
          address: address,
          values: transform(binding.snapshot, address),
        );
        final revision = committedRevision = await _trackWrite(
          binding.write(
            expectedRevision: binding.snapshot.revision,
            operation: operation,
          ),
        );
        if (revision == null) throw StateError('角色变量已变化，请重试');
      } else {
        throw ArgumentError.value(scope, 'scope', '不是共享变量作用域');
      }
      requireLease();
      await refreshActiveVariables();
      requireLease();
      invalidateNativePluginInputs();
      return committedRevision;
    } finally {
      removeListener(checkLease);
      lease.revoke();
    }
  }

  Future<void> saveNativeResourceOverrides(
    ChatSessionSettingsToken token,
    ChatResourceSelection value,
  ) async {
    if (!isSettingsCurrent(token) || !canChangeResources) {
      throw StateError('当前会话暂时无法修改资源');
    }
    final session = currentSession!;
    if (session.resources == value) return;
    session.resources = value;
    session.changed(DateTime.now().toUtc());
    if (!await _trackWrite(_persistence.save(session))) {
      throw StateError('无法保存当前会话资源覆盖');
    }
  }

  /// 发布已成功后，租约失效只阻止确认，不跳过原会话与磁盘结果的同步。
  bool _canAcknowledgeWrite(bool Function() current) {
    try {
      return current();
    } on Object {
      // 准入检查可能抛错；磁盘既已提交，异常同样只能拒绝 ACK，不能跳过同步。
      return false;
    }
  }


  PluginScopedGenerationRepository _pluginGenerationRepository(
    PluginGenerationAuthorization authorization,
  ) => PluginScopedGenerationRepository(
    delegate: _runner.repository,
    scope: PluginModelGenerationScope.authorized(authorization),
  );


  Stream<ChatGenerationEvent> streamNativeRawDetailed(
    String sessionId,
    NyxRawGenerationRequest request, {
    required PluginGenerationAuthorization authorization,
    required ChatSessionSettingsToken token,
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) async* {
    final session = currentSession;
    final aborted = Completer<bool>();
    var active = true;
    void Function()? cancelGeneration;
    bool valid() =>
        active &&
        authorization.isCurrent &&
        authorization.scope.sessionId == sessionId &&
        isSettingsCurrent(token) &&
        canChangeModel &&
        _memorySummary == null &&
        _pluginGenerationWork == null &&
        !_disposed &&
        !_writesFrozen &&
        !_retiredAfterRestore &&
        isCurrent() &&
        identical(currentSession, session) &&
        session?.id == sessionId &&
        !(request.cancellationToken?.isCancelled ?? false);
    void abort() {
      if (!active) return;
      authorization.close();
      if (!aborted.isCompleted) aborted.complete(false);
      cancelGeneration?.call();
    }

    void check() {
      if (!valid()) abort();
    }

    void requireCurrent() {
      if (!valid() || aborted.isCompleted) throw StateError('原始生成已取消或租约失效');
    }

    requireCurrent();
    if (_nativeRawOperations.isNotEmpty) {
      throw const ChatFailure(ChatFailureKind.interrupted);
    }
    addListener(check);
    _nativeRawOperations.add(abort);
    void Function()? revoke = abort;
    unawaited(revoked.then((_) => revoke?.call()));
    unawaited(
      request.cancellationToken?.whenCancelled.then((_) => revoke?.call()),
    );
    StreamIterator<ChatGenerationEvent>? iterator;
    try {
      final configuration = await _modelSelection.loadConfiguration();
      if (!valid() || aborted.isCompleted) return;
      final target = _modelSelection.decisionTarget(configuration, session!);
      final identity = request.conversationIdentity;
      final pinned = identity == null
          ? null
          : _nativeRawConversations[identity];
      if (pinned != null &&
          (pinned.sessionId != sessionId ||
              pinned.revision != configuration.revision ||
              pinned.target != target)) {
        throw StateError('工具对话的模型连接已变化');
      }
      final connection =
          pinned?.connection ??
          _modelSelection
              .allocate(configuration, session: session, target: target)
              ?.plan
              .candidates
              .firstOrNull
              ?.connection;
      if (connection == null) throw StateError('当前会话未配置可用模型');
      if (identity != null && pinned == null) {
        _nativeRawConversations[identity] = (
          sessionId: sessionId,
          revision: configuration.revision,
          target: target,
          connection: connection,
        );
      }
      // 生成对象在构造时读取调用链用途，同步包裹即可计入插件用量。
      final repository = _pluginGenerationRepository(authorization);
      final messages = [
        if (request.systemPrompt != null)
          ChatMessage(
            role: ChatMessageRole.system,
            content: request.systemPrompt!,
          ),
        for (final message in request.messages)
          ChatMessage(
            role: ChatMessageRole.values.byName(message.role),
            content: message.text,
            toolCalls: message.toolCalls,
            toolCallId: message.toolCallId,
            toolName: message.toolName,
            providerParts: message.providerParts,
          ),
      ];
      final sampling = SamplingParameters(maxTokens: request.maxTokens);
      final generation = runWithUsagePurpose(
        UsagePurpose.plugin,
        () => request.options.isEmpty
            ? repository.generate(
                connection: connection,
                messages: messages,
                sampling: sampling,
              )
            : repository.generateDetailed(
                connection: connection,
                messages: messages,
                sampling: sampling,
                options: request.options,
              ),
      );
      cancelGeneration = generation.cancel;
      iterator = StreamIterator(generation.events);
      while (true) {
        if (!valid() || aborted.isCompleted) return;
        final moved = await Future.any([iterator.moveNext(), aborted.future]);
        if (!valid() || aborted.isCompleted) return;
        if (!moved) return;
        yield iterator.current;
        if (iterator.current is ChatCompleted) return;
      }
    } on ChatFailure {
      rethrow;
    } catch (_) {
      // 原始生成只返回公开失败分类，底层连接异常不得带出凭据或响应正文。
      throw const ChatFailure(ChatFailureKind.request);
    } finally {
      revoke = null;
      active = false;
      authorization.close();
      _nativeRawOperations.remove(abort);
      removeListener(check);
      cancelGeneration?.call();
      await iterator?.cancel();
    }
  }

  bool canStartPluginGeneration(
    ChatSessionSettingsToken token,
    ChatPluginGrant grant,
  ) =>
      grant.capabilities.contains('chat.generate') &&
      isPluginGrantActive(token, grant) &&
      canChangeModel &&
      _memorySummary == null &&
      _pluginGenerationWork == null;

  /// 兼容旧调用签名；缺少宿主签发凭据时准入返回 null，不创建生成尝试。
  ChatPluginGenerationOperation? startPluginGeneration({
    PluginGenerationAuthorization? authorization,
    required ChatSessionSettingsToken token,
    required ChatPluginGrant grant,
    required int expectedRevision,
    required String input,
    List<ChatMessage>? rawMessages,
    int? maxChatHistory,
    required bool Function() isRendererCurrent,
    void Function(String)? onDelta,
  }) => _startPluginGeneration(
    authorization: authorization,
    token: token,
    grant: grant,
    expectedRevision: expectedRevision,
    input: input,
    rawMessages: rawMessages,
    maxChatHistory: maxChatHistory,
    isRendererCurrent: isRendererCurrent,
    onDelta: onDelta,
  );

  /// 受信任的原生插件入口与脚本生成共用保存屏障、配额及可取消生成管线。
  /// 调用方提供真实发布身份，授权和当前渲染租约必须同时有效。
  ChatPluginGenerationOperation? startNativePluginGeneration({
    required NyxPluginRelease release,
    required PluginGenerationAuthorization authorization,
    required ChatSessionSettingsToken token,
    required int expectedRevision,
    required String input,
    int? maxChatHistory,
    required bool Function() isRendererCurrent,
  }) {
    if (authorization.scope.pluginId != release.manifest.id ||
        authorization.scope.digest != release.digest) {
      return null;
    }
    return _startPluginGeneration(
      authorization: authorization,
      token: token,
      expectedRevision: expectedRevision,
      input: input,
      maxChatHistory: maxChatHistory,
      isRendererCurrent: isRendererCurrent,
    );
  }

  /// 保留旧表格调用入口；新原生插件使用带发布身份的通用入口。
  ChatPluginGenerationOperation? startBuiltinTableGeneration({
    required PluginGenerationAuthorization authorization,
    required ChatSessionSettingsToken token,
    required int expectedRevision,
    required String input,
    required bool Function() isRendererCurrent,
  }) => _startPluginGeneration(
    authorization: authorization,
    token: token,
    expectedRevision: expectedRevision,
    input: input,
    rawMessages: [ChatMessage(role: ChatMessageRole.user, content: input)],
    isRendererCurrent: isRendererCurrent,
  );

  ChatPluginGenerationOperation? _startPluginGeneration({
    required PluginGenerationAuthorization? authorization,
    required ChatSessionSettingsToken token,
    ChatPluginGrant? grant,
    required int expectedRevision,
    required String input,
    List<ChatMessage>? rawMessages,
    int? maxChatHistory,
    required bool Function() isRendererCurrent,
    void Function(String)? onDelta,
  }) {
    final session = currentSession;
    final canGenerate = grant == null
        ? isSettingsCurrent(token) &&
              canChangeModel &&
              _memorySummary == null &&
              _pluginGenerationWork == null
        : canStartPluginGeneration(token, grant);
    if (session == null ||
        authorization == null ||
        !authorization.isCurrent ||
        authorization.scope.sessionId != session.id ||
        (grant != null &&
            (authorization.scope.pluginId != grant.id ||
                authorization.scope.digest != grant.digest)) ||
        _nativeRawOperations.isNotEmpty ||
        (grant != null && session.revision != expectedRevision) ||
        !canGenerate ||
        !isRendererCurrent()) {
      return null;
    }
    final List<ChatMessage>? raw;
    try {
      raw = rawMessages == null
          ? null
          : ChatAuxiliaryGeneration.freezeRawMessages(rawMessages);
    } on ChatFailure catch (failure) {
      return ChatPluginGenerationOperation(
        result: Future<String>.error(failure),
        cancel: () {},
      );
    }
    late final ChatAuxiliaryGeneration job;
    bool authorityCurrent() =>
        authorization.isCurrent &&
        identical(currentSession, session) &&
        (grant == null
            ? isSettingsCurrent(token)
            : isPluginGrantActive(token, grant)) &&
        isRendererCurrent();
    bool current() => identical(_pluginGeneration, job) && authorityCurrent();
    job = ChatAuxiliaryGeneration(
      revision: expectedRevision,
      repository: _pluginGenerationRepository(authorization),
      isAuthorized: current,
      flush: () async =>
          session.dirty ? await _saveStable(session) : !session.saveFailed,
      prepare: () => _generation._prepareAuxiliaryGeneration(
        session,
        revision: expectedRevision,
        input: input,
        raw: raw,
        maxChatHistory: maxChatHistory,
        isCurrent: current,
      ),
      rawMessages: raw,
    );
    _pluginGeneration = job;
    _generationEpoch++;
    final work = Future<String>.microtask(() => job.run(onDelta: onDelta));
    _pluginGenerationWork = work;
    void releaseWork() {
      if (identical(_pluginGenerationWork, work)) _pluginGenerationWork = null;
    }

    unawaited(
      work.then<void>(
        (_) => releaseWork(),
        onError: (Object _) {
          releaseWork();
        },
      ),
    );
    final result = job
        .settle(work)
        .whenComplete(() {
          if (identical(_pluginGeneration, job)) {
            _pluginGeneration = null;
            _notify();
          }
        })
        .then((text) {
          if (job.isCancelled || !authorityCurrent()) {
            throw const ChatFailure(ChatFailureKind.interrupted);
          }
          return text;
        });
    late final Future<void> tracked;
    tracked = result
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _generationTasks.remove(tracked));
    _generationTasks.add(tracked);
    _notify();
    return ChatPluginGenerationOperation(
      result: result,
      cancel: () {
        if (identical(_pluginGeneration, job) && _cancelPluginGeneration()) {
          _notify();
        }
      },
    );
  }

  bool _cancelPluginGeneration() {
    final job = _pluginGeneration;
    if (job == null) return false;
    _pluginGeneration = null;
    job.cancel();
    return true;
  }

  /// Call from trusted application code only, after approval of this exact
  /// request. Exactly one of [input] (preset) and [rawMessages] is required.
  /// The source check must become false synchronously on loss of authority;
  /// [sourceRevoked] also wakes work blocked in a save, route read or transport.
  ChatCardGenerationAuthorization? authorizeCardGeneration({
    required ChatSessionSettingsToken token,
    required int expectedRevision,
    required DateTime deadline,
    required bool Function() isSourceCurrent,
    required Future<void> sourceRevoked,
    String? input,
    List<ChatMessage>? rawMessages,
    List<ChatPromptInjection> injectedPrompts = const [],
  }) {
    final session = currentSession;
    if (session == null ||
        !isSettingsCurrent(token) ||
        session.revision != expectedRevision ||
        !deadline.isAfter(DateTime.now())) {
      return null;
    }
    if ((input == null) == (rawMessages == null)) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    List<ChatMessage>? raw;
    if (rawMessages != null) {
      raw = ChatAuxiliaryGeneration.freezeRawMessages(rawMessages);
    } else {
      ChatGenerationPromptPlanner.contentBytes(input!);
    }
    final authorization = ChatCardGenerationAuthorization._(
      owner: this,
      session: session,
      token: token,
      revision: expectedRevision,
      deadline: deadline,
      isSourceCurrent: isSourceCurrent,
      sourceRevoked: sourceRevoked,
      input: input ?? '',
      rawMessages: raw,
      injectedPrompts: List.unmodifiable(injectedPrompts),
    );
    if (authorization._isCurrent) return authorization;
    authorization.revoke();
    return null;
  }

  ChatCardGenerationOperation? startCardGeneration(
    ChatCardGenerationAuthorization authorization,
  ) {
    if (!identical(authorization._owner, this) ||
        authorization._claimed ||
        !authorization._isCurrent ||
        !canChangeModel ||
        _memorySummary != null ||
        _cardGenerationWork != null) {
      return null;
    }
    authorization._claimed = true;
    final session = authorization._session;
    final revision = authorization._revision;
    final raw = authorization._rawMessages;
    final injected = authorization._injectedPrompts;
    late final ChatAuxiliaryGeneration job;
    bool current() =>
        identical(_cardGeneration, job) && authorization._isCurrent;
    job = ChatAuxiliaryGeneration(
      repository: _runner.repository,
      revision: revision,
      isAuthorized: current,
      flush: () async {
        if (session.dirty && !await _saveStable(session)) return false;
        return !session.dirty && !session.saveFailed;
      },
      prepare: () => _generation._prepareAuxiliaryGeneration(
        session,
        revision: revision,
        input: authorization._input,
        raw: raw,
        isCurrent: current,
      ),
      rawMessages: raw,
      injects: injected,
    );
    _cardGeneration = job;
    authorization._watch(() {
      if (identical(_cardGeneration, job) && _cancelCardGeneration()) {
        _notify();
      }
    });
    // 保留准备槽直到实际异步读取结束，避免连续取消堆积脱离控制的读取。
    // 已排队的保存仍由正常写入跟踪负责，备份无需等待已撤销的只读准备。
    final work = Future<String>.microtask(job.run);
    _cardGenerationWork = work;
    void releaseWork() {
      if (identical(_cardGenerationWork, work)) _cardGenerationWork = null;
    }

    unawaited(
      work.then<void>(
        (_) => releaseWork(),
        onError: (Object _) {
          releaseWork();
        },
      ),
    );
    final settled = job.settle(work);
    final result = settled
        .whenComplete(() {
          authorization._unwatch();
          if (identical(_cardGeneration, job)) {
            _cardGeneration = null;
            _notify();
          }
        })
        .then((text) {
          // 清理时通知的同步监听器也可能切换会话或撤销来源。
          if (job.isCancelled || !authorization._isCurrent) {
            throw const ChatFailure(ChatFailureKind.interrupted);
          }
          return text;
        });
    late final Future<void> tracked;
    tracked = result
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _generationTasks.remove(tracked));
    _generationTasks.add(tracked);
    _notify();
    return ChatCardGenerationOperation._(result, authorization.revoke);
  }

  bool _cancelCardGeneration() {
    final job = _cardGeneration;
    if (job == null) return false;
    _cardGeneration = null;
    job.cancel();
    return true;
  }

  /// 读取当前会话的模型目标与配置快照；公开元数据由插件资源映射过滤。
  Future<ModelConfiguration> loadNativePluginModelConfiguration() async {
    final value = await _modelSelection.loadConfiguration();
    final session = currentSession;
    if (session == null) return value;
    return value.select(_modelSelection.effectiveTarget(value, session));
  }

  /// Chooses who the user is in this conversation; null follows the default.

  Future<PersonaLibrary> savePersonaLibrary(
    PersonaLibrary library, {
    required bool Function() isCurrent,
  }) async {
    final repository = _personas.repository;
    if (repository == null) throw StateError('unavailable');
    final saved = await repository.saveGuarded(library, isCurrent: isCurrent);
    _personas.library = saved;
    _personas.failed = false;
    _personas.apply(sessions);
    _notify();
    return saved;
  }

  /// 以会话 CAS 保存人设引用，成功后才发布当前会话的内存状态。
  Future<bool> saveSessionPersonaGuarded(
    String? personaId, {
    required bool Function() isCurrent,
  }) async {
    final session = currentSession;
    final token = captureSettings();
    if (session == null || token == null || !isCurrent()) return false;
    final expectedRevision = session.revision;
    bool ownsRevision() =>
        !_retiredAfterRestore &&
        identical(_catalog.find(token.sessionId), session) &&
        session.revision == expectedRevision;
    bool current() =>
        !_disposeStarted &&
        isCurrent() &&
        isSettingsCurrent(token) &&
        identical(currentSession, session) &&
        ownsRevision();
    final candidate = ChatSession.fromSnapshot(session.snapshot())
      ..personaId = personaId
      ..changed(DateTime.now().toUtc());
    final saved = await _trackWrite(
      _persistence.saveGuarded(
        session,
        candidate.snapshot(),
        expectedRevision: expectedRevision,
        isCurrent: current,
      ),
    );
    final active = _canAcknowledgeWrite(current);
    if (saved && ownsRevision()) {
      session.personaId = personaId;
      session.revision = candidate.revision;
      session.updatedAt = candidate.updatedAt;
      session.savedRevision = candidate.revision;
      session.saveFailed = false;
      _personas.apply([session]);
      _notify();
    }
    return saved && active;
  }

  /// Picks up personas edited elsewhere, such as in the workshop.
  Future<void> refreshPersonas() async {
    final epoch = _selectionEpoch;
    final libraryChanged = await _personas.refreshIfChanged();
    if (_disposed || _writesFrozen || _retiredAfterRestore || !_catalog.ready) {
      return;
    }
    if (epoch != _selectionEpoch) {
      return;
    }
    final appliedChanged = _personas.apply(sessions);
    if (libraryChanged || appliedChanged) {
      _notify();
    }
  }

}
