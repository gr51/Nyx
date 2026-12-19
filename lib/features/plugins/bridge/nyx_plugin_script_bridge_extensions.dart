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
    if (args.containsKey('metadataBytes') && args.containsKey('metadata')) {
      throw _failure('invalid_arguments');
    }
    final metadata = args.containsKey('metadataBytes')
        ? _decodeResourceContent(args, key: 'metadataBytes')
        : _optionalMap(args, 'metadata');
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
        ...metadata,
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

  Object? _setStage(Map<String, Object?> args) {
    final hasSprite = args.containsKey('sprite') || args.containsKey('spriteBase64');
    final hasBackground =
        args.containsKey('background') || args.containsKey('backgroundBase64');
    if (!hasSprite && !hasBackground) {
      throw _failure('invalid_arguments');
    }
    final spriteBytes = hasSprite
        ? _decodeStageImage(args['sprite'] ?? args['spriteBase64'])
        : null;
    final backgroundBytes = hasBackground
        ? _decodeStageImage(args['background'] ?? args['backgroundBase64'])
        : null;
    _host.ui.setStage(
      spriteBytes: spriteBytes,
      hasSprite: hasSprite,
      backgroundBytes: backgroundBytes,
      hasBackground: hasBackground,
    );
    return true;
  }

  Uint8List? _decodeStageImage(Object? raw) {
    if (raw == null) return null;
    if (raw is Uint8List) {
      if (raw.length > NyxPluginStageScene.maxImageBytes) {
        throw _failure('invalid_arguments');
      }
      return raw.isEmpty ? null : raw;
    }
    if (raw is List) {
      if (raw.length > NyxPluginStageScene.maxImageBytes) {
        throw _failure('invalid_arguments');
      }
      final bytes = Uint8List(raw.length);
      for (var i = 0; i < raw.length; i++) {
        final v = raw[i];
        if (v is! int || v < 0 || v > 255) throw _failure('invalid_arguments');
        bytes[i] = v;
      }
      return bytes.isEmpty ? null : bytes;
    }
    if (raw is String) {
      var trimmed = raw.trim();
      if (trimmed.isEmpty) return null;
      if (trimmed.startsWith('data:')) {
        final comma = trimmed.indexOf(',');
        if (comma < 0 || !trimmed.substring(0, comma).contains(';base64')) {
          throw _failure('invalid_arguments');
        }
        trimmed = trimmed.substring(comma + 1).trim();
      }
      // Base64 上界粗校验，避免超大字符串在 decode 前占满内存。
      const maxChars = ((NyxPluginStageScene.maxImageBytes + 2) ~/ 3) * 4 + 64;
      if (trimmed.length > maxChars) throw _failure('invalid_arguments');
      try {
        final decoded = base64Decode(trimmed);
        if (decoded.length > NyxPluginStageScene.maxImageBytes) {
          throw _failure('invalid_arguments');
        }
        return decoded.isEmpty ? null : decoded;
      } on FormatException {
        throw _failure('invalid_arguments');
      }
    }
    throw _failure('invalid_arguments');
  }

  Object? _extension(String operation, Map<String, Object?> args) {
    if (operation == 'extensions.unregister') {
      final kind = _string(args, 'kind');
      final id = _scriptIdentifier(args, 'id');
      if (!_matchesRegistration('$kind/$id', args)) return false;
      final removed = _unregisterScriptExtension(kind, id);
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
          install = () =>
              _host.extensions.registerReplyVariableProjection(item);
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
      'extensions.registerScriptSandbox' => 'scriptSandbox',
      _ => throw _failure('unsupported'),
    };
    final id = kind == 'cardRuntime'
        ? _host.pluginId
        : _scriptIdentifier(args, 'id');
    final callbackId = _scriptIdentifier(args, 'callbackId');
    Future<Object?> callback(Map<String, Object?> data) => _callback(
      callbackId,
      {
        ...data,
        if (kind == 'importer' && data['bytes'] is List<int>)
          'bytes': _bytes.encode(data['bytes']! as List<int>),
      },
      timeout: kind == 'importer' || kind == 'scriptSandbox'
          ? const Duration(minutes: 3)
          : const Duration(seconds: 30),
    );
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
          _host.pluginId,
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
          includeConversation: _boolean(args, 'includeConversation', false),
          conversationCallback: (document, current) => _callback(callbackId, {
            'conversationBytes': _bytes.encode(document),
          }, isRequestCurrent: current),
        );
        install = () => _host.extensions.registerExporter(item);
      case 'cardRuntime':
        final handlesWorldbooks = _boolean(args, 'handlesWorldbooks', false);
        final handlesRegex = _boolean(args, 'handlesRegex', false);
        final item = _ScriptCardRuntime(
          id,
          _scriptProtocols(args),
          (request, data) {
            return _callback(
              callbackId,
              data,
              revoked: request.revoked,
              isRequestCurrent: request.isCurrent,
              timeout: const Duration(minutes: 2),
            );
          },
          renderSurface: _boolean(args, 'renderSurface', false),
        );
        install = () => _host.extensions.registerCardRuntime(
          item,
          handlesWorldbooks: handlesWorldbooks,
          handlesRegex: handlesRegex,
        );
      case 'scriptSandbox':
        final item = _ScriptSandboxRuntime(
          id,
          _scriptProtocols(args),
          (request, arguments) {
            final staticDocument = arguments['phase'] == 'staticDocument';
            return _callback(
              callbackId,
              {
                'sessionId': request.sessionId,
                'cardId': request.cardId,
                'protocol': request.protocol,
                'sandboxId': request.sandboxId,
                for (final entry in arguments.entries)
                  entry.key: staticDocument && entry.key == 'htmlBytes'
                      ? _bytes.encode(utf8.encode(entry.value! as String))
                      : entry.value,
              },
              revoked: request.revoked,
              isRequestCurrent: request.isCurrent,
              jsonOnly: false,
              timeout: const Duration(minutes: 3),
            );
          },
          handlesStaticClicks: _boolean(args, 'handlesStaticClicks', false),
          handlesStaticDocuments: _boolean(
            args,
            'handlesStaticDocuments',
            false,
          ),
        );
        install = () =>
            _host.extensions.registerScriptSandbox(item, owner: this);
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

  bool _unregisterScriptExtension(String kind, String id) =>
      kind == 'scriptSandbox'
      ? _host.extensions.unregisterScriptSandbox(id, owner: this)
      : _host.extensions.unregister(kind, id);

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

Set<String> _scriptProtocols(Map<String, Object?> args) {
  final protocols = _scriptStrings(args['protocols']);
  if (protocols.isEmpty ||
      protocols.length > 64 ||
      protocols.any((value) => value.isEmpty || value.length > 128)) {
    throw _failure('invalid_arguments');
  }
  return protocols.toSet();
}

List<int> _scriptBytes(Object? value) {
  if (value is Map<String, Object?>) value = value['bytes'];
  if (value is Uint8List) return value.asUnmodifiableView();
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
    'scriptSandbox' => NyxScriptSandboxContent(
      NyxScriptSandboxDocument(
        protocol: _string(data, 'protocol'),
        html: _nullableString(data, 'html') ?? '',
        useConversationDocuments: _boolean(
          data,
          'useConversationDocuments',
          false,
        ),
        staticFallback: _boolean(data, 'staticFallback', false),
        bridgeScript: _scriptBridgeSource(data),
        initialDataJson: _scriptInitialDataJson(data),
        externalResourcesEnabled: _boolean(
          data,
          'externalResourcesEnabled',
          true,
        ),
        backgroundScripts: switch (data['backgroundScripts']) {
          null => const [],
          final List<Object?> scripts when scripts.length <= 32 => [
            for (final raw in scripts)
              NyxScriptSandboxBackgroundScript(
                id: _scriptIdentifier(_map(raw), 'id'),
                source: _scriptBackgroundSource(_map(raw)),
                initialData: _optionalMap(_map(raw), 'initialData'),
                module: _boolean(_map(raw), 'module', false),
              ),
          ],
          _ => throw _failure('invalid_arguments'),
        },
      ),
    ),
    _ => throw _failure('invalid_arguments'),
  };
}

String _scriptBridgeSource(Map<String, Object?> data) {
  if (!data.containsKey('bridgeScriptBytes')) {
    return _nullableString(data, 'bridgeScript') ?? '';
  }
  if (data.containsKey('bridgeScript')) throw _failure('invalid_arguments');
  final bytes = _scriptBytes(data['bridgeScriptBytes']);
  if (bytes.length > 2 * 1024 * 1024) {
    throw _failure('response_too_large');
  }
  return utf8.decode(bytes);
}

String _scriptInitialDataJson(Map<String, Object?> data) {
  if (!data.containsKey('initialDataBytes') &&
      !data.containsKey('initialDataJson')) {
    return '{}';
  }
  if (data.containsKey('initialDataBytes') &&
      data.containsKey('initialDataJson')) {
    throw _failure('invalid_arguments');
  }
  try {
    final source = data.containsKey('initialDataBytes')
        ? utf8.decode(_scriptBytes(data['initialDataBytes']))
        : _string(data, 'initialDataJson');
    for (var index = 0; index < source.length; index++) {
      final unit = source.codeUnitAt(index);
      if (unit >= 0xd800 && unit <= 0xdbff) {
        if (index + 1 >= source.length ||
            source.codeUnitAt(index + 1) < 0xdc00 ||
            source.codeUnitAt(index + 1) > 0xdfff) {
          throw _failure('invalid_arguments');
        }
        index++;
      } else if (unit >= 0xdc00 && unit <= 0xdfff) {
        throw _failure('invalid_arguments');
      }
    }
    if (jsonDecode(source) is! Map) {
      throw _failure('invalid_arguments');
    }
    return source;
  } on FormatException {
    throw _failure('invalid_arguments');
  }
}

String _scriptBackgroundSource(Map<String, Object?> script) {
  final bytes = script['sourceBytes'];
  if (bytes == null) return _string(script, 'source');
  if (script.containsKey('source')) throw _failure('invalid_arguments');
  return utf8.decode(_scriptBytes(bytes));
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
  const _ScriptImporter(
    this.id,
    this.label,
    this.priority,
    this.callback,
    this.pluginId,
  );
  @override
  final String id;
  @override
  final String label;
  @override
  final int priority;
  final _ScriptExtensionCallback callback;
  final String pluginId;

  @override
  Future<NyxImportResult?> tryImport(String fileName, List<int> bytes) async {
    final result = await callback({'fileName': fileName, 'bytes': bytes});
    if (result == null) return null;
    final fields = _map(result);
    final status = fields['status'];
    if (status == 'unhandled') return null;
    if (status == 'rejected' || fields['rejected'] == true) {
      final reason = fields['reason'];
      final kind = fields['kind'];
      return NyxImportResult.rejected(
        reason is String && reason.trim().isNotEmpty
            ? reason.trim()
            : 'invalid_format',
        rejectedKind: kind is String && kind.trim().isNotEmpty
            ? kind.trim()
            : null,
      );
    }
    final catalog = fields['catalog'];
    final character = fields['character'];
    final projection = fields['characterProjection'];
    final chat = fields['chat'];
    final rawNotice = fields['notice'];
    if (character != null && projection != null) {
      throw _failure('invalid_arguments');
    }
    NyxImportNotice? notice;
    if (rawNotice != null) {
      final noticeMap = _map(rawNotice);
      final label = _scriptLabel(noticeMap, 'label', max: 120);
      final message = _string(noticeMap, 'message').trim();
      if (message.isEmpty ||
          message.length > 1000 ||
          message.contains('\u0000')) {
        throw _failure('invalid_arguments');
      }
      notice = NyxImportNotice(
        label: label,
        message: message,
        requiresCompatibilityMode: _boolean(
          noticeMap,
          'requiresCompatibilityMode',
          false,
        ),
      );
    }
    // 大目录沿现有文档私有字节通道返回，不提高普通 JSON RPC 的帧限额；业务解码由导入协调层执行。
    final catalogPayload = catalog == null
        ? null
        : NyxCatalogImportPayload(
            catalog is List
                ? _scriptBytes(catalog)
                : utf8.encode(jsonEncode(_map(catalog))),
          );
    final characterPayload = projection != null
        ? NyxCharacterImportPayload.projection(
            _map(projection),
            inputBytes: bytes,
          )
        : character == null
        ? null
        : NyxCharacterImportPayload.document(
            character is Uint8List
                ? character
                : character is List
                ? _scriptBytes(character)
                : utf8.encode(jsonEncode(_map(character))),
          );
    return NyxImportResult(
      chat: chat == null
          ? null
          : NyxChatImportPayload(
              bytes: chat is List
                  ? _scriptBytes(chat)
                  : utf8.encode(jsonEncode(_map(chat))),
              pluginId: pluginId,
            ),
      character: characterPayload,
      catalog: catalogPayload,
      notice: notice,
    );
  }
}

final class _ScriptExporter implements NyxConversationExporter {
  const _ScriptExporter(
    this.id,
    this.label,
    this.fileName,
    this.mimeType,
    this.callback, {
    required this.includeConversation,
    required this.conversationCallback,
  });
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
  final bool includeConversation;
  final Future<Object?> Function(List<int>, bool Function())
  conversationCallback;

  @override
  Future<List<int>> export() async => _scriptBytes(await callback(const {}));

  @override
  Future<List<int>> exportConversation(
    List<int> document, {
    required bool Function() isCurrent,
  }) async => _scriptBytes(await conversationCallback(document, isCurrent));
}

final class _ScriptCardRuntime
    implements NyxCardRuntimeSurface, NyxCardTextRewriter {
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
  final Future<Object?> Function(
    NyxCardRuntimeRequest request,
    Map<String, Object?> arguments,
  )
  callback;
  final bool renderSurface;
  NyxCardRuntimeRequest? _request;

  @override
  Future<List<String>> rewriteTexts(
    List<({String text, String placement, int? depth})> texts, {
    required String stage,
  }) async {
    final request = _request;
    if (request == null) throw StateError('card runtime not attached');
    final result = await callback(request, {
      'phase': 'rewrite',
      'stage': stage,
      'texts': [
        for (final item in texts)
          {'text': item.text, 'placement': item.placement, 'depth': item.depth},
      ],
    });
    return _scriptStrings(result);
  }

  @override
  Future<NyxRenderedContent?> buildSurface(
    NyxCardRuntimeRequest request,
  ) async {
    if (!renderSurface) return null;
    final result = await callback(request, {
      'phase': 'surface',
      'cardId': request.cardId,
      'protocol': request.protocol,
      'requires': request.requires,
    });
    return result == null ? null : _scriptContent(result);
  }

  @override
  Future<void> attach(NyxCardRuntimeRequest request) async {
    _request = request;
    await callback(request, {
      'cardId': request.cardId,
      'protocol': request.protocol,
      'requires': request.requires,
    });
  }
}

final class _ScriptSandboxRuntime
    implements
        NyxScriptSandboxRuntime,
        NyxScriptSandboxStaticClicks,
        NyxScriptSandboxStaticDocuments {
  _ScriptSandboxRuntime(
    this.id,
    Set<String> protocols,
    this.callback, {
    required this.handlesStaticClicks,
    required this.handlesStaticDocuments,
  }) : protocols = Set<String>.unmodifiable(protocols);

  @override
  final String id;
  @override
  final Set<String> protocols;
  @override
  final bool handlesStaticClicks;
  @override
  final bool handlesStaticDocuments;
  final Future<Object?> Function(
    NyxScriptSandboxRequest request,
    Map<String, Object?> arguments,
  )
  callback;

  @override
  Future<void> attach(NyxScriptSandboxRequest request) async {
    await callback(request, const {'phase': 'attach'});
  }

  @override
  Future<Object?> handleMessage(
    NyxScriptSandboxRequest request,
    Map<String, Object?> message,
  ) => callback(request, {'phase': 'message', 'message': message});

  @override
  Future<String?> resolveStaticClick(
    NyxScriptSandboxRequest request,
    String source,
  ) async {
    final output = await callback(request, {
      'phase': 'staticClick',
      'source': source,
    });
    return output is String ? output : null;
  }

  @override
  Future<String?> renderStaticDocument(
    NyxScriptSandboxRequest request,
    NyxScriptSandboxStaticDocument document,
  ) async {
    final output = await callback(request, {
      'phase': 'staticDocument',
      'frameId': document.frameId,
      'messageId': document.messageId,
      'messageIndex': document.messageIndex,
      'selection': document.selection,
      'htmlBytes': document.html,
    });
    if (output == null) return null;
    final bytes = _scriptBytes(_map(output)['htmlBytes']);
    if (bytes.length > 1024 * 1024) throw _failure('response_too_large');
    return utf8.decode(bytes);
  }
}
