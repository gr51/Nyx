// 定义 Nyx 原生插件的资源、命令、文件、网络、存储、设置、界面与扩展点门面。
part of 'nyx_plugin_sdk.dart';

final class NyxPluginResources {
  const NyxPluginResources._(this._access, this._ports);
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  NyxPluginResourcePorts get _resourcePorts => _ports is NyxPluginResourcePorts
      ? _ports as NyxPluginResourcePorts
      : throw UnsupportedError('宿主尚未提供会话资源能力');
  Future<NyxPluginResourceSnapshot> read() {
    _require('resources.read');
    return _access._call(() async {
      final snapshot = await _resourcePorts.readResources(_access);
      return NyxPluginResourceSnapshot(
        worldbookEntries: snapshot.worldbookEntries,
        regexState: snapshot.regexState,
      );
    });
  }

  Future<void> requestOverrides(Map<String, Object?> overrides) {
    _require('resources.write');
    _requireActiveAccess(_access);
    final copy = _copyMap(overrides);
    return (_resourceQueues[_ports] ??= _SdkMutationQueue()).run(
      () => _access._call(
        () => _resourcePorts.requestResourceOverrides(_access, copy),
      ),
    );
  }

  NyxPluginResourceDocumentPorts get _documents =>
      _ports is NyxPluginResourceDocumentPorts
      ? _ports as NyxPluginResourceDocumentPorts
      : throw UnsupportedError('宿主尚未提供资源文档能力');

  /// 即使目录为空也能取得 CAS 所需目录修订，scope 默认为当前会话。
  Future<Map<String, Object?>> catalog({
    NyxResourceScope scope = NyxResourceScope.session,
  }) => _readDocument(
    () async =>
        _resourceMap(await _documents.readResourceCatalog(_access, scope)),
  );

  Future<List<Map<String, Object?>>> list(
    NyxResourceKind kind, {
    NyxResourceScope scope = NyxResourceScope.session,
  }) => _readDocument(
    () async => [
      for (final item in await _documents.listResourceDocuments(
        _access,
        kind,
        scope,
      ))
        _resourceMap(item),
    ],
  );

  Future<NyxPluginResourceDocument?> get(
    NyxResourceKind kind,
    String id, {
    NyxResourceScope scope = NyxResourceScope.session,
  }) => _readDocument(
    () => _documents.readResourceDocument(_access, kind, id, scope),
  );

  Future<List<NyxPluginResourceDocument?>> getMany(
    NyxResourceKind kind,
    List<String> ids, {
    NyxResourceScope scope = NyxResourceScope.session,
  }) => _readDocument(
    () => _documents.readResourceDocuments(_access, kind, ids, scope),
  );

  Future<NyxPluginResourceDocument?> currentPreset() =>
      _readDocument(() => _documents.readCurrentPreset(_access));
  Future<Map<String, Object?>?> currentPersona() =>
      _readDocument(() => _documents.readCurrentPersona(_access));
  Future<Map<String, Object?>?> currentModel() =>
      _readDocument(() => _documents.readCurrentModel(_access));
  Future<T> _readDocument<T>(Future<T> Function() read) {
    _require('resources.read');
    return _access._call(read);
  }

  Future<Map<String, Object?>> currentCharacter() {
    _require('character.read');
    return _access._call(() async {
      final port = _ports;
      if (port is! NyxPluginCharacterReadPorts) {
        throw UnsupportedError('宿主尚未提供当前角色只读能力');
      }
      return _resourceMap(
        await (port as NyxPluginCharacterReadPorts).readCurrentCharacter(
          _access,
        ),
      );
    });
  }

  /// 默认随会话持久化正文隔离；显式 global 才能修改共享工坊目录。
  Future<NyxPluginResourceDocument> create(
    NyxResourceKind kind,
    Map<String, Object?> content, {
    NyxResourceScope scope = NyxResourceScope.session,
    required int expectedCatalogRevision,
  }) {
    final copy = _resourceMap(content, maxBytes: null);
    return _writeDocument(
      scope,
      () => _documents.createResourceDocument(
        _access,
        kind,
        copy,
        scope,
        expectedCatalogRevision: expectedCatalogRevision,
      ),
    );
  }

  Future<NyxPluginResourceDocument> update(
    NyxResourceKind kind,
    String id,
    Map<String, Object?> content, {
    NyxResourceScope scope = NyxResourceScope.session,
    required int expectedRevision,
    required int expectedCatalogRevision,
    int? expectedSessionRevision,
  }) {
    final copy = _resourceMap(content, maxBytes: null);
    var targetSessionRevision = expectedSessionRevision;
    Future<NyxPluginResourceDocument> write() => _writeDocument(
      scope,
      () => _documents.updateResourceDocument(
        _access,
        kind,
        id,
        copy,
        scope,
        expectedRevision: expectedRevision,
        expectedCatalogRevision: expectedCatalogRevision,
        onCommitted: expectedSessionRevision == null
            ? null
            : (revision) => targetSessionRevision = revision,
      ),
    );
    if (expectedSessionRevision == null) return write();
    if (scope != NyxResourceScope.session ||
        expectedSessionRevision < 0 ||
        expectedSessionRevision >= 9007199254740991) {
      throw ArgumentError('会话资源提交修订无效');
    }
    final revisions = _ports;
    if (revisions is! NyxPluginConversationRevisionPorts) {
      throw UnsupportedError('宿主未提供会话修订检查');
    }
    return _access.runWithCurrentCheck(() {
      if ((revisions as NyxPluginConversationRevisionPorts)
              .readConversationRevision(_access) !=
          targetSessionRevision) {
        throw StateError('conflict');
      }
    }, write);
  }

  Future<void> delete(
    NyxResourceKind kind,
    String id, {
    NyxResourceScope scope = NyxResourceScope.session,
    required int expectedRevision,
    required int expectedCatalogRevision,
  }) => _writeDocument(
    scope,
    () => _documents.deleteResourceDocument(
      _access,
      kind,
      id,
      scope,
      expectedRevision: expectedRevision,
      expectedCatalogRevision: expectedCatalogRevision,
    ),
  );

  Future<T> _writeDocument<T>(
    NyxResourceScope scope,
    Future<T> Function() write,
  ) {
    _requireActiveAccess(_access);
    _access._check();
    return (_resourceQueues[_ports] ??= _SdkMutationQueue()).run(() {
      _requireActiveAccess(_access);
      return _access._call(write);
    });
  }

  void _require(String permission) {
    _access._check();
  }
}

final class NyxPluginCommands {
  NyxPluginCommands._(this._access, this._entry, this._isStarting);
  final NyxPluginAccess _access;
  final _RuntimePlugin _entry;
  final bool Function() _isStarting;
  Map<String, NyxPluginCommand> get registered {
    _require(allowStarting: true);
    return Map.unmodifiable({
      for (final command in _entry.commands.values)
        command.name: NyxPluginCommand(
          name: command.name,
          description: command.description,
          parameters: command.parameters,
          action: (arguments) async {
            _require();
            if (!identical(_entry.commands[command.name], command)) {
              throw StateError('命令已撤销或被替换');
            }
            await run(command.name, arguments);
          },
        ),
    });
  }

  void register(NyxPluginCommand command) {
    _require(allowStarting: true);
    if (_entry.commands.containsKey(command.name)) {
      throw ArgumentError.value(command.name, 'name', '命令已注册');
    }
    _entry.commands[command.name] = command;
  }

  bool unregister(String name) {
    _require(allowStarting: true);
    return _entry.commands.remove(name) != null;
  }

  Future<void> run(String name, Map<String, Object?> arguments) async {
    _require();
    final command =
        _entry.commands[name] ??
        (throw ArgumentError.value(name, 'name', '未知命令'));
    if (arguments.length != command.parameters.length ||
        arguments.keys.any((key) => !command.parameters.containsKey(key))) {
      throw ArgumentError('命令参数无效');
    }
    if (!_entry.runningCommands.add(name)) throw StateError('命令正在执行');
    try {
      await _access._call(() async {
        await command.action(_copyMap(arguments));
      });
    } finally {
      _entry.runningCommands.remove(name);
    }
  }

  void _require({bool allowStarting = false}) {
    _access._check();
    if (!_access._active && !(allowStarting && _isStarting())) {
      throw StateError('插件尚未激活');
    }
  }
}

Map<String, Object?> _copyMap(Map<String, Object?> value) =>
    Map<String, Object?>.from(VariableValues(value).entries);

Map<String, Object?> _mutableMap(Map<String, Object?> value) =>
    (jsonDecode(jsonEncode(value)) as Map).cast<String, Object?>();

NyxPluginMessage _copyMessage(NyxPluginMessage message) => NyxPluginMessage(
  id: message.id,
  role: message.role,
  text: message.text,
  swipeIndex: message.swipeIndex,
  hidden: message.hidden,
  swipes: List.unmodifiable(message.swipes),
  toolCalls: List.unmodifiable(message.toolCalls.map(_copyMap)),
  toolCallId: message.toolCallId,
  toolName: message.toolName,
  providerParts: List.unmodifiable(message.providerParts.map(_copyMap)),
);

void _requireActiveAccess(NyxPluginAccess access) {
  if (!access._active) throw StateError('插件尚未激活');
}

final class NyxPluginFiles {
  const NyxPluginFiles._(this._access, this._ports, this._read);

  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  final Future<List<int>> Function(String path) _read;

  /// 只读当前包资产，拒绝绝对路径、跳级、路径编码和平台路径分隔符。
  Future<List<int>> readAsset(String relativePath) {
    if (relativePath.length > 512 ||
        relativePath
            .split('/')
            .any(
              (part) =>
                  part == '.' ||
                  part == '..' ||
                  !RegExp(r'^[A-Za-z0-9_. -]+$').hasMatch(part) ||
                  part.endsWith('.') ||
                  part.endsWith(' '),
            )) {
      throw const PluginPackageException('files', '插件资源路径无效');
    }
    return _read(relativePath);
  }
}

final class NyxPluginNetwork {
  const NyxPluginNetwork._(this.request);

  final Future<NyxPluginNetworkResponse> Function(
    NyxPluginNetworkRequest request,
  )
  request;
}

final class NyxPluginStorage {
  const NyxPluginStorage._(this._host, this._repository);

  final NyxPluginHostContext _host;
  final PluginSessionStateRepository _repository;
  static const _prefix = 'nyx.kv.';

  Future<String?> get(String key) => _host._call(
    'storage.local',
    () => _repository.get(_host._access.scope, _storageKey(key)),
  );

  Future<Map<String, String>> read() => _host._call(
    'storage.local',
    () async => Map.unmodifiable({
      for (final entry in (await _repository.read(_host._access.scope)).entries)
        if (entry.key.startsWith(_prefix))
          entry.key.substring(_prefix.length): entry.value,
    }),
  );

  Future<void> set(String key, String value) => _host._write(
    'storage.local',
    () => _repository.set(
      _host._access.scope,
      _storageKey(key),
      value,
      isCurrent: () => _host._access.isCurrent,
    ),
  );

  Future<void> delete(String key) => _host._write(
    'storage.local',
    () => _repository.delete(
      _host._access.scope,
      _storageKey(key),
      isCurrent: () => _host._access.isCurrent,
    ),
  );

  static String _storageKey(String key) {
    if (!RegExp(r'^[A-Za-z0-9_.-]{1,121}$').hasMatch(key)) {
      throw ArgumentError.value(key, 'key');
    }
    return '$_prefix$key';
  }
}

/// 声明式设置仅能访问该清单中的键；未保存时使用字段默认值。
final class NyxPluginSettings {
  NyxPluginSettings._(this._host, this._repository)
    : fields = PluginManifest.settingsFields(
        _host.release.manifest.contributions.toJson(),
      ) {
    unawaited(_host.revoked.then((_) => _changes.close()));
  }

  final NyxPluginHostContext _host;
  final PluginSessionStateRepository _repository;
  final _changes = StreamController<String>.broadcast();
  Stream<String> get changes => _changes.stream;
  final List<PluginSettingField> fields;

  Future<Map<String, Object?>> read() => _host._access._call(() async {
    final stored = await _repository.read(_host._access.scope);
    return Map.unmodifiable({
      for (final field in fields)
        field.key: _decode(field, stored[_settingKey(field.key)]),
    });
  });

  Future<T?> get<T>(String key) => _host._access._call<T?>(() async {
    final field = _field(key);
    final raw = await _repository.get(_host._access.scope, _settingKey(key));
    final value = _decode(field, raw);
    if (value == null) return null;
    if (value is! T) throw ArgumentError('设置 $key 的读取类型不匹配');
    return value as T;
  });

  /// null 清除该值的覆盖，后续读取回到字段默认值。
  Future<void> set<T>(String key, T? value) => _host._access._call(() async {
    _host._requireActive();
    if (!_field(key).isValidValue(value)) {
      throw ArgumentError.value(value, key, '设置值与声明不符');
    }
    await _repository.set(
      _host._access.scope,
      _settingKey(key),
      jsonEncode(value),
      isCurrent: () => _host._access.isCurrent,
    );
    if (_host._access.isCurrent && !_changes.isClosed) _changes.add(key);
  });

  PluginSettingField _field(String key) {
    for (final field in fields) {
      if (field.key == key) return field;
    }
    throw ArgumentError.value(key, 'key', '未声明的插件设置');
  }

  // 将清单允许的任意键映射到旧仓库的有界 ASCII 键空间。
  static String _settingKey(String key) =>
      'nyx.settings.${_settingsKeyEncoder(key)}';

  static Object? _decode(PluginSettingField field, String? raw) {
    final Object? value;
    try {
      value = (raw == null ? null : jsonDecode(raw)) ?? field.defaultValue;
    } on FormatException {
      throw const PluginStateException(PluginStateIssue.corrupt);
    }
    if (!field.isValidValue(value)) {
      throw const PluginStateException(PluginStateIssue.corrupt);
    }
    return field.type == PluginSettingFieldType.slider && value is num
        ? value.toDouble()
        : value;
  }
}

String _settingsKeyEncoder(String input) =>
    sha256.convert(utf8.encode(input)).toString();

enum NyxPluginOverlayKind {
  dialog,
  bottomSheet,
  floatingButton;

  static NyxPluginOverlayKind of(PluginSlotContribution contribution) =>
      switch (contribution.metadata['presentation']) {
        'bottomSheet' => bottomSheet,
        'floatingButton' => floatingButton,
        _ => dialog,
      };
}

final class NyxPluginOverlay {
  const NyxPluginOverlay._(this.contribution, this.kind);

  final PluginSlotContribution contribution;
  final NyxPluginOverlayKind kind;
}

/// 插件通过 `stage.set` 提供的舞台立绘/背景覆盖，随插件租约撤销或会话切换自动清除。
final class NyxPluginStageScene {
  const NyxPluginStageScene._({
    required this.pluginId,
    required this.revision,
    this.spriteBytes,
    this.backgroundBytes,
  });

  static const int maxImageBytes = 4 * 1024 * 1024;

  final String pluginId;
  final int revision;
  final Uint8List? spriteBytes;
  final Uint8List? backgroundBytes;
}

final class NyxPluginUi {
  const NyxPluginUi._(this._host, this._runtime, this._entry);

  final NyxPluginHostContext _host;
  final NyxPluginRuntimeRegistry _runtime;
  final _RuntimePlugin _entry;

  /// 同一 ID 再注册会更新贡献；旧按钮和旧浮层失效。
  void register(PluginSlotContribution contribution) {
    _host._require('ui.render');
    if (contribution.pluginId != _host.pluginId ||
        contribution.contributionId.trim().isEmpty ||
        !_host.release.manifest.contributions.slots.contains(
          contribution.slot,
        )) {
      throw const PluginPackageException('slot', '插件贡献不属于其声明的槽位');
    }
    _entry.slots[contribution.contributionId] = contribution;
    _runtime._slotsChanged(_entry);
  }

  void unregister(String contributionId) {
    _host._require('ui.render');
    if (_entry.slots.remove(contributionId) != null) {
      _runtime._slotsChanged(_entry);
    }
  }

  bool showOverlay(String contributionId) {
    _host._require('ui.render');
    final item = _entry.slots[contributionId];
    return item != null && _runtime.showOverlay(item);
  }

  bool dismissOverlay([String? contributionId]) {
    _host._require('ui.render');
    final open = _runtime.overlay;
    if (open == null ||
        !_runtime._isActive(_entry) ||
        open.contribution.pluginId != _host.pluginId ||
        (contributionId != null &&
            open.contribution.contributionId != contributionId)) {
      return false;
    }
    _runtime.dismissOverlay(open);
    return true;
  }

  /// 更新视觉小说舞台的立绘或背景；未传入的槽位保持现状，传入空字节清除对应槽位。
  void setStage({
    Uint8List? spriteBytes,
    bool hasSprite = false,
    Uint8List? backgroundBytes,
    bool hasBackground = false,
  }) {
    _host._require('ui.render');
    if (spriteBytes != null &&
        spriteBytes.length > NyxPluginStageScene.maxImageBytes) {
      throw ArgumentError.value(
        spriteBytes.length,
        'spriteBytes',
        '舞台立绘超出 4MB 上限',
      );
    }
    if (backgroundBytes != null &&
        backgroundBytes.length > NyxPluginStageScene.maxImageBytes) {
      throw ArgumentError.value(
        backgroundBytes.length,
        'backgroundBytes',
        '舞台背景超出 4MB 上限',
      );
    }
    _runtime._setStage(
      _entry,
      spriteBytes: spriteBytes,
      hasSprite: hasSprite,
      backgroundBytes: backgroundBytes,
      hasBackground: hasBackground,
    );
  }

  /// 清除当前插件设置的视觉小说舞台立绘与背景覆盖。
  bool clearStage() {
    _host._require('ui.render');
    return _runtime._clearStage(_entry);
  }
}

/// 扩展点注册入口。一方与三方插件共用，注册随租约撤销自动清除。
final class NyxPluginExtensionPoints {
  const NyxPluginExtensionPoints._(this._host, this._runtime, this._entry);

  final NyxPluginHostContext _host;
  final NyxPluginRuntimeRegistry _runtime;
  final _RuntimePlugin _entry;

  void _put<T>(Map<String, T> target, String id, T value) {
    _host._access._check();
    target[id] = value;
    _runtime._slotsChanged(_entry);
  }

  void registerPromptProcessor(NyxPromptProcessor value) =>
      _put(_entry.promptProcessors, value.id, value);

  /// 首次启动只暂存，整个依赖组成功激活后才对回复读取器可见。
  void registerReplyVariableProjection(NyxReplyVariableProjection value) =>
      _put(_entry.variableProjections, value.id, value);

  /// 格式解释由插件提供；SDK 负责注册所有权与同步撤销。
  void registerRuleImportInterpreter(RuleImportBlockInterpreter value) =>
      _put(_entry.ruleInterpreters, value.id, value);

  void registerStatusHudSource(NativeStatusHudSource value) =>
      _put(_entry.hudSources, value.id, value);

  void registerReplyProcessor(NyxReplyProcessor value) =>
      _put(_entry.replyProcessors, value.id, value);

  void registerMessageRenderer(NyxMessageRenderer value) =>
      _put(_entry.messageRenderers, value.id, value);

  void registerSessionLayer(NyxSessionLayer value) =>
      _put(_entry.sessionLayers, value.id, value);

  /// 请求宿主主动展示本插件已登记的会话层 [layerId]；是否展示由宿主决定。
  /// 宿主展示后完成为 true；宿主拒绝、被新请求替换或租约撤销时完成为 false。
  Future<bool> requestPresent(String layerId) {
    _host._require('ui.render');
    if (!_entry.sessionLayers.containsKey(layerId)) {
      throw ArgumentError.value(layerId, 'layerId', '会话层未登记');
    }
    final request = NyxSessionLayerPresentRequest._(_entry, layerId);
    _runtime._requestPresent(request);
    unawaited(
      _host.revoked.then((_) => _runtime.completePresent(request, false)),
    );
    return request._done.future;
  }

  void registerExporter(NyxExporter value) =>
      _put(_entry.exporters, value.id, value);

  void registerCardRuntime(
    NyxCardRuntime value, {
    bool handlesWorldbooks = false,
    bool handlesRegex = false,
  }) {
    _host._access._check();
    final id = value.pluginId;
    _entry.cardRuntimes[id] = value;
    _entry.cardRuntimeRegistrations[id] = (
      token: Object(),
      handlesWorldbooks: handlesWorldbooks,
      handlesRegex: handlesRegex,
    );
    _runtime._slotsChanged(_entry);
  }

  /// 相同 ID 的新注册替换本租约的旧注册，并关闭它创建的连接。
  void registerScriptSandbox(NyxScriptSandboxRuntime value, {Object? owner}) {
    _host._access._check();
    final id = value.id;
    final protocols = Set<String>.unmodifiable(value.protocols);
    if (!RegExp(r'^[A-Za-z0-9_.:-]{1,128}$').hasMatch(id) ||
        protocols.isEmpty ||
        protocols.length > 64 ||
        protocols.any((value) => value.isEmpty || value.length > 128)) {
      throw ArgumentError('沙箱 ID 或协议无效');
    }
    final previous = _entry.scriptSandboxes[id];
    _entry.scriptSandboxes[id] = _ScriptSandboxRegistration(
      value,
      protocols,
      owner,
    );
    previous?.close();
    _runtime._slotsChanged(_entry);
  }

  /// 文档清理可提供 owner，确保旧文档仅移除自己登记的运行时。
  bool unregisterScriptSandbox(String id, {Object? owner}) {
    _host._access._check();
    final registration = _entry.scriptSandboxes[id];
    if (registration == null ||
        (owner != null && !identical(registration.owner, owner))) {
      return false;
    }
    _entry.scriptSandboxes.remove(id);
    registration.close();
    _runtime._slotsChanged(_entry);
    return true;
  }

  /// 只移除本插件登记的扩展，不影响其他插件；同类同 ID 可再次注册。
  bool unregister(String kind, String id) {
    _host._access._check();
    final bool removed;
    switch (kind) {
      case 'promptProcessor':
        removed = _entry.promptProcessors.remove(id) != null;
      case 'replyVariableProjection':
        removed = _entry.variableProjections.remove(id) != null;
      case 'ruleImportInterpreter':
        removed = _entry.ruleInterpreters.remove(id) != null;
      case 'statusHudSource':
        removed = _entry.hudSources.remove(id) != null;
      case 'replyProcessor':
        removed = _entry.replyProcessors.remove(id) != null;
      case 'messageRenderer':
        removed = _entry.messageRenderers.remove(id) != null;
      case 'sessionLayer':
        removed = _entry.sessionLayers.remove(id) != null;
        final pending = _runtime._presentRequest;
        if (pending != null &&
            identical(pending._entry, _entry) &&
            pending.layerId == id) {
          _runtime.completePresent(pending, false);
        }
      case 'exporter':
        removed = _entry.exporters.remove(id) != null;
      case 'cardRuntime':
        removed = _entry.cardRuntimes.remove(id) != null;
        _entry.cardRuntimeRegistrations.remove(id);
      case 'scriptSandbox':
        return unregisterScriptSandbox(id);
      case 'importer':
        removed = _entry.importers.remove(id) != null;
        if (removed) {
          NyxImporterRegistry.instance.unregister(
            _host.pluginId,
            id,
            owner: _entry,
          );
        }
      default:
        throw ArgumentError.value(kind, 'kind', '未知扩展类型');
    }
    if (removed) _runtime._slotsChanged(_entry);
    return removed;
  }

  /// 导入器随运行实例一起发布，租约撤销时移除该实例的登记。
  void registerImporter(NyxImporter value) {
    _host._access._check();
    _entry.importers[value.id] = value;
    if (_host._access._active) _entry.publishImporter(value);
  }
}

