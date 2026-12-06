// 将脚本回调适配为通用扩展点、命令和声明式槽位，注册随文档撤销。
part of 'nyx_plugin_script_bridge.dart';

extension _ScriptExtensionDispatch on NyxPluginScriptBridge {
  Object? _registerCommand(Map<String, Object?> args) {
    final name = _scriptIdentifier(args, 'name');
    final callback = _scriptIdentifier(args, 'callbackId');
    final parameters = _optionalMap(args, 'parameters');
    if (parameters.values.any((value) => value is! String)) {
      throw _failure('invalid_arguments');
    }
    final command = NyxPluginCommand(
      name: name,
      description: _scriptLabel(args, 'description', max: 240),
      parameters: parameters.cast<String, String>(),
      action: (arguments) async {
        await _callback(callback, {'arguments': arguments});
      },
    );
    final registrationId = _installScriptRegistration(
      'command/$name',
      callback,
      () {
        _host.commands.register(command);
      },
    );
    return {'id': name, 'registrationId': registrationId};
  }

  Object? _registerUi(Map<String, Object?> args) {
    final id = _scriptIdentifier(args, 'id');
    final slot = PluginSlotId.tryParse(_string(args, 'slot'));
    if (slot == null) throw _failure('invalid_arguments');
    final callback = args['callbackId'] == null
        ? null
        : _scriptIdentifier(args, 'callbackId');
    final contribution = PluginSlotContribution(
      contributionId: id,
      pluginId: _host.pluginId,
      slot: slot,
      label: _scriptLabel(args, 'label'),
      subtitle: _nullableString(args, 'subtitle'),
      iconName: _nullableString(args, 'iconName'),
      badge: _nullableString(args, 'badge'),
      priority: _scriptPriority(args),
      enabled: _boolean(args, 'enabled', true),
      visible: _boolean(args, 'visible', true),
      selected: _boolean(args, 'selected', false),
      metadata: {
        ..._optionalMap(args, 'metadata'),
        if (args.containsKey('data')) 'data': args['data'],
      },
      onAction: callback == null
          ? null
          : (data) async {
              await _callback(callback, {'contextData': data});
            },
    );
    final registrationId = _installScriptRegistration('ui/$id', callback, () {
      _host.ui.register(contribution);
    });
    return {'id': id, 'registrationId': registrationId};
  }

  Object? _extension(String operation, Map<String, Object?> args) {
    if (operation == 'extensions.unregister') {
      final kind = _string(args, 'kind');
      final id = _scriptIdentifier(args, 'id');
      if (!_matchesRegistration('$kind/$id', args)) return false;
      final removed = _host.extensions.unregister(kind, id);
      _releaseRegistration('$kind/$id');
      return removed;
    }
    if (operation == 'extensions.present' ||
        operation == 'extensions.requestPresent') {
      final id = _scriptIdentifier(args, 'layerId');
      return _longOperation(args, () => _host.extensions.requestPresent(id));
    }
    final declarativeKind = switch (operation) {
      'extensions.registerReplyVariableProjection' => 'replyVariableProjection',
      'extensions.registerRuleImportInterpreter' => 'ruleImportInterpreter',
      'extensions.registerStatusHudSource' => 'statusHudSource',
      _ => null,
    };
    if (declarativeKind != null) {
      final id = _scriptIdentifier(args, 'id');
      // These consumers are synchronous. Compile a bounded JSON descriptor,
      // never an asynchronous callback or an eagerly committed variable patch.
      final void Function() install;
      switch (declarativeKind) {
        case 'replyVariableProjection':
          final item = NyxDeclarativeExtensions.replyVariableProjection(args);
          install = () => _host.extensions.registerReplyVariableProjection(item);
        case 'ruleImportInterpreter':
          final item = NyxDeclarativeExtensions.ruleImportInterpreter(args);
          install = () => _host.extensions.registerRuleImportInterpreter(item);
        case 'statusHudSource':
          final item = NyxDeclarativeExtensions.statusHudSource(args);
          install = () => _host.extensions.registerStatusHudSource(item);
        default:
          throw _failure('unsupported');
      }
      final registrationId = _installScriptRegistration(
        '$declarativeKind/$id',
        null,
        install,
      );
      return {'id': id, 'registrationId': registrationId};
    }
    final kind = switch (operation) {
      'extensions.registerPromptProcessor' => 'promptProcessor',
      'extensions.registerReplyProcessor' => 'replyProcessor',
      'extensions.registerMessageRenderer' => 'messageRenderer',
      'extensions.registerSessionLayer' => 'sessionLayer',
      'extensions.registerImporter' => 'importer',
      'extensions.registerExporter' => 'exporter',
      'extensions.registerCardRuntime' => 'cardRuntime',
      _ => throw _failure('unsupported'),
    };
    final id = kind == 'cardRuntime'
        ? _host.pluginId
        : _scriptIdentifier(args, 'id');
    final callbackId = _scriptIdentifier(args, 'callbackId');
    Future<Object?> callback(Map<String, Object?> data) =>
        _callback(callbackId, {
          ...data,
          if (kind == 'importer' && data['bytes'] is List<int>)
            'bytes': _bytes.encode(data['bytes']! as List<int>),
        });
    final priority = _scriptPriority(args);
    final void Function() install;
    switch (kind) {
      case 'promptProcessor':
        final item = _ScriptPromptProcessor(id, priority, callback);
        install = () => _host.extensions.registerPromptProcessor(item);
      case 'replyProcessor':
        final item = _ScriptReplyProcessor(id, priority, callback);
        install = () => _host.extensions.registerReplyProcessor(item);
      case 'messageRenderer':
        final item = _ScriptMessageRenderer(id, priority, callback);
        install = () => _host.extensions.registerMessageRenderer(item);
      case 'sessionLayer':
        final layerKind = switch (_string(args, 'kind')) {
          'floating' => NyxSessionLayerKind.floating,
          'fullscreen' => NyxSessionLayerKind.fullscreen,
          _ => throw _failure('invalid_arguments'),
        };
        final item = _ScriptSessionLayer(
          id,
          _scriptLabel(args, 'label'),
          _nullableString(args, 'iconName') ?? 'extension',
          layerKind,
          callback,
        );
        install = () => _host.extensions.registerSessionLayer(item);
      case 'importer':
        final item = _ScriptImporter(
          id,
          _scriptLabel(args, 'label'),
          priority,
          callback,
        );
        install = () => _host.extensions.registerImporter(item);
      case 'exporter':
        final fileName = _scriptLabel(args, 'fileName', max: 128);
        if (fileName.contains('/') ||
            fileName.contains('\\') ||
            fileName == '.' ||
            fileName == '..') {
          throw _failure('invalid_arguments');
        }
        final item = _ScriptExporter(
          id,
          _scriptLabel(args, 'label'),
          fileName,
          _scriptLabel(args, 'mimeType'),
          callback,
        );
        install = () => _host.extensions.registerExporter(item);
      case 'cardRuntime':
        final protocols = _scriptStrings(args['protocols']);
        if (protocols.isEmpty ||
            protocols.length > 64 ||
            protocols.any((value) => value.isEmpty || value.length > 128)) {
          throw _failure('invalid_arguments');
        }
        final item = _ScriptCardRuntime(
          id,
          protocols.toSet(),
          callback,
          renderSurface: _boolean(args, 'renderSurface', false),
        );
        install = () => _host.extensions.registerCardRuntime(item);
      default:
        throw _failure('unsupported');
    }
    final registrationId = _installScriptRegistration(
      '$kind/$id',
      callbackId,
      install,
    );
    return {'id': id, 'registrationId': registrationId};
  }

  int _installScriptRegistration(
    String key,
    String? callback,
    void Function() install,
  ) {
    _check();
    if (!_registrations.containsKey(key) && _registrations.length >= 128) {
      throw _failure('callback_limit');
    }
    if (callback != null) _claimCallback(callback);
    try {
      install();
    } on Object {
      if (callback != null) _callbacks.remove(callback);
      rethrow;
    }
    _releaseRegistration(key);
    _registrations[key] = [?callback];
    final registrationId = ++_sequence;
    _registrationVersions[key] = registrationId;
    return registrationId;
  }
}

typedef _ScriptExtensionCallback = Future<Object?> Function(
  Map<String, Object?> arguments,
);

String _scriptIdentifier(Map<String, Object?> args, String key) {
  final value = _string(args, key);
  if (!RegExp(r'^[A-Za-z0-9_.:-]{1,128}$').hasMatch(value)) {
    throw _failure('invalid_arguments');
  }
  return value;
}

String _scriptLabel(Map<String, Object?> args, String key, {int max = 120}) {
  final value = _string(args, key);
  if (value.trim().isEmpty ||
      value.length > max ||
      value.runes.any((rune) => rune < 32 || rune == 127)) {
    throw _failure('invalid_arguments');
  }
  return value;
}

int _scriptPriority(Map<String, Object?> args) {
  final value = _integer(args, 'priority') ?? _integer(args, 'order') ?? 0;
  if (value < -1000000 || value > 1000000) {
    throw _failure('invalid_arguments');
  }
  return value;
}

List<String> _scriptStrings(Object? value) {
  if (value is! List || value.any((element) => element is! String)) {
    throw _failure('invalid_arguments');
  }
  return List<String>.unmodifiable(value.cast<String>());
}

List<int> _scriptBytes(Object? value) {
  if (value is Map<String, Object?>) value = value['bytes'];
  if (value is! List ||
      value.any((element) => element is! int || element < 0 || element > 255)) {
    throw _failure('invalid_arguments');
  }
  return List<int>.unmodifiable(value.cast<int>());
}

NyxRenderedContent _scriptContent(Object? value) {
  final data = _map(value);
  return switch (_string(data, 'type')) {
    'markdown' => NyxMarkdownContent(_string(data, 'markdown')),
    'html' => NyxHtmlContent(_string(data, 'html')),
    _ => throw _failure('invalid_arguments'),
  };
}

final class _ScriptPromptProcessor implements NyxPromptProcessor {
  const _ScriptPromptProcessor(this.id, this.priority, this.callback);
  @override
  final String id;
  @override
  final int priority;
  final _ScriptExtensionCallback callback;

  @override
  Future<List<String>> process(List<String> fragments) async {
    final result = await callback({'fragments': List<String>.of(fragments)});
    return _scriptStrings(
      result is Map<String, Object?> ? result['fragments'] : result,
    );
  }
}

final class _ScriptReplyProcessor implements NyxReplyProcessor {
  const _ScriptReplyProcessor(this.id, this.priority, this.callback);
  @override
  final String id;
  @override
  final int priority;
  final _ScriptExtensionCallback callback;

  @override
  Future<void> onReply(NyxReplyContext context) async {
    await callback({
      'sessionId': context.sessionId,
      'serial': context.serial,
      'turnId': context.turnId,
      'messageId': context.messageId,
      'text': context.text,
    });
  }
}

final class _ScriptMessageRenderer implements NyxMessageRenderer {
  const _ScriptMessageRenderer(this.id, this.priority, this.callback);
  @override
  final String id;
  @override
  final int priority;
  final _ScriptExtensionCallback callback;

  @override
  Future<NyxRenderedContent?> render(NyxMessageRenderContext context) async {
    final result = await callback({
      'messageId': context.messageId,
      'role': context.role,
      'text': context.text,
      'isStreaming': context.isStreaming,
    });
    return result == null ? null : _scriptContent(result);
  }
}

final class _ScriptSessionLayer implements NyxSessionLayer {
  const _ScriptSessionLayer(
    this.id,
    this.label,
    this.iconName,
    this.kind,
    this.callback,
  );
  @override
  final String id;
  @override
  final String label;
  @override
  final String iconName;
  @override
  final NyxSessionLayerKind kind;
  final _ScriptExtensionCallback callback;

  @override
  Future<NyxRenderedContent> build() async =>
      _scriptContent(await callback(const {}));
}

final class _ScriptImporter implements NyxImporter {
  const _ScriptImporter(this.id, this.label, this.priority, this.callback);
  @override
  final String id;
  @override
  final String label;
  @override
  final int priority;
  final _ScriptExtensionCallback callback;

  @override
  Future<NyxImportResult?> tryImport(String fileName, List<int> bytes) async {
    final result = await callback({'fileName': fileName, 'bytes': bytes});
    if (result == null) return null;
    final catalog = _map(result)['catalog'];
    final snapshot = ResourceCatalogMapper.decode(
      utf8.encode(jsonEncode(_map(catalog))),
    );
    return NyxImportResult(
      resources: [
        for (final kind in ResourceKind.values) ...snapshot.resources(kind),
      ],
    );
  }
}

final class _ScriptExporter implements NyxExporter {
  const _ScriptExporter(
    this.id,
    this.label,
    this.fileName,
    this.mimeType,
    this.callback,
  );
  @override
  final String id;
  @override
  final String label;
  @override
  final String fileName;
  @override
  final String mimeType;
  final _ScriptExtensionCallback callback;

  @override
  Future<List<int>> export() async => _scriptBytes(await callback(const {}));
}

final class _ScriptCardRuntime implements NyxCardRuntimeSurface {
  _ScriptCardRuntime(
    this.pluginId,
    Set<String> protocols,
    this.callback, {
    this.renderSurface = false,
  }) : protocols = Set<String>.unmodifiable(protocols);
  @override
  final String pluginId;
  @override
  final Set<String> protocols;
  final _ScriptExtensionCallback callback;
  final bool renderSurface;

  @override
  Future<NyxRenderedContent?> buildSurface(
    NyxCardRuntimeRequest request,
  ) async {
    if (!renderSurface) return null;
    final result = await callback({
      'phase': 'surface',
      'cardId': request.cardId,
      'protocol': request.protocol,
      'requires': request.requires,
    });
    return result == null ? null : _scriptContent(result);
  }

  @override
  Future<void> attach(NyxCardRuntimeRequest request) async {
    await callback({
      'cardId': request.cardId,
      'protocol': request.protocol,
      'requires': request.requires,
    });
  }
}
