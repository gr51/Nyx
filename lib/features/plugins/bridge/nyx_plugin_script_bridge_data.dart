// 将通用脚本的数据、变量、生成和表格调用映射到现有会话 SDK。
part of 'nyx_plugin_script_bridge.dart';

abstract interface class NyxPluginMessagePaginationPorts {
  static final _bindings = Expando<NyxPluginMessagePaginationPorts>();

  static void bind(
    NyxPluginHostContext host,
    NyxPluginMessagePaginationPorts ports,
  ) => _bindings[host] = ports;

  static NyxPluginMessagePaginationPorts? forHost(NyxPluginHostContext host) =>
      _bindings[host];

  Future<List<NyxPluginMessage>> readMessagePage(
    NyxPluginHostContext plugin, {
    required int limit,
    int offset = 0,
  });
}

abstract interface class NyxPluginButtonPorts {
  static final _bindings = Expando<NyxPluginButtonPorts>();

  static void bind(NyxPluginHostContext host, NyxPluginButtonPorts ports) =>
      _bindings[host] = ports;

  static NyxPluginButtonPorts? forHost(NyxPluginHostContext host) =>
      _bindings[host];

  void setButtons(
    NyxPluginHostContext plugin,
    List<Map<String, Object?>> buttons, {
    required bool Function() isDocumentCurrent,
    required Future<void> Function(String name) onPress,
  });

  List<Map<String, Object?>> listButtons(NyxPluginHostContext plugin);

  Future<void> pressButton(NyxPluginHostContext plugin, String name);
}

abstract interface class NyxPluginMacroRegistrationPorts {
  static final _bindings = Expando<NyxPluginMacroRegistrationPorts>();

  static void bind(
    NyxPluginHostContext host,
    NyxPluginMacroRegistrationPorts ports,
  ) => _bindings[host] = ports;

  static NyxPluginMacroRegistrationPorts? forHost(NyxPluginHostContext host) =>
      _bindings[host];

  int registerMacro(
    NyxPluginHostContext plugin,
    String name,
    String callbackId, {
    required bool Function() isRegistrationCurrent,
  });

  bool unregisterMacro(
    NyxPluginHostContext plugin,
    String name, {
    int? registrationId,
  });

  Map<String, String> listMacros(NyxPluginHostContext plugin);
}

extension _ScriptData on NyxPluginScriptBridge {
  Future<Object?> _data(String operation, Map<String, Object?> a) async {
    switch (operation) {
      case 'script.buttons.set':
      case 'buttons.set':
        if (a.length != 1 || !a.containsKey('buttons')) {
          throw _failure('invalid_arguments');
        }
        final buttons = _list(a, 'buttons');
        if (buttons.length > 64) throw _failure('invalid_arguments');
        _buttonPorts.setButtons(
          _host,
          [for (final button in buttons) _map(button)],
          isDocumentCurrent: () => _current,
          onPress: (name) => _send({'type': 'button', 'name': name}),
        );
        return null;
      case 'buttons.list':
        if (a.isNotEmpty) throw _failure('invalid_arguments');
        return _buttonPorts.listButtons(_host);
      case 'buttons.press':
        if (a.length != 1 || !a.containsKey('name')) {
          throw _failure('invalid_arguments');
        }
        await _buttonPorts.pressButton(_host, _string(a, 'name'));
        _check();
        return null;
      case 'macro.register':
        final name = _string(a, 'name');
        final registrationId = _macroRegistrationPorts.registerMacro(
          _host,
          name,
          _scriptIdentifier(a, 'callbackId'),
          isRegistrationCurrent: () => _current,
        );
        return {'id': name, 'registrationId': registrationId};
      case 'macro.unregister':
        return _macroRegistrationPorts.unregisterMacro(
          _host,
          _string(a, 'name'),
          registrationId: _integer(a, 'registrationId'),
        );
      case 'macro.list':
        return _macroRegistrationPorts.listMacros(_host);
      case 'variables.read':
        return _host.variables.read(_string(a, 'key'));
      case 'variables.write':
        await _host.variables.write(_string(a, 'key'), a['value']);
        return null;
      case 'variables.readScope':
        return _host.variables.readScope(_scope(a));
      case 'variables.replaceScope':
        await _host.variables.replaceScope(_scope(a), _map(a['values']));
        return null;
      case 'variables.patchScope':
        await _host.variables.patchScope(_scope(a), _map(a['patch']));
        return null;
      case 'variables.readMessage':
        return _host.variables.readMessage(
          _string(a, 'messageId'),
          swipeIndex: _integer(a, 'swipeIndex'),
        );
      case 'variables.replaceMessage':
        await _host.variables.replaceMessage(
          _string(a, 'messageId'),
          _map(a['values']),
          swipeIndex: _integer(a, 'swipeIndex'),
        );
        return null;
      case 'variables.updateVariablesWith':
        final callbackId = _string(a, 'callbackId');
        final scope = _scope(a);
        return _longOperation(a, () async {
          _claimCallback(callbackId);
          try {
            await _host.variables.updateVariablesAsync(
              scope,
              (current) async =>
                  _map(await _callback(callbackId, {'current': current})),
              checkCurrent: _check,
            );
          } finally {
            _callbacks.remove(callbackId);
          }
          return null;
        });
      case 'chat.countTokens':
        if (a.keys.any((key) => key != 'text' && key != 'textBytes') ||
            a.containsKey('text') == a.containsKey('textBytes')) {
          throw _failure('invalid_arguments');
        }
        return _host.tokens.count(
          a.containsKey('textBytes')
              ? utf8.decode(_scriptBytes(a['textBytes']))
              : _string(a, 'text'),
        );
      case 'chat.turn':
        if (a.isNotEmpty) throw _failure('invalid_arguments');
        final turn = await _host.chat.turn();
        _check();
        return turn == null
            ? null
            : {
                'userText': turn.userText,
                'generationMode': turn.generationMode,
                'messageCount': turn.messageCount,
              };
      case 'chat.readMessages':
        final limit = RangeError.checkValueInInterval(
          _integer(a, 'limit') ?? 100,
          1,
          4096,
          'limit',
        );
        final offset = RangeError.checkNotNegative(
          _integer(a, 'offset') ?? 0,
          'offset',
        );
        final page = offset == 0
            ? await _host.chat.readMessages(limit: limit)
            : await (NyxPluginMessagePaginationPorts.forHost(_host) ??
                      (throw _failure('unsupported')))
                  .readMessagePage(_host, limit: limit, offset: offset);
        final messages = [
          for (final message in page) _messageJson(message),
        ];
        _check();
        // 门面可选用现有字节通道读取大消息集；原始调用默认仍返回数组。
        return _boolean(a, 'asBytes', false)
            ? _bytes.encode(utf8.encode(jsonEncode(messages)))
            : messages;
      case 'chat.setDraft':
        await _host.chat.setDraft(_string(a, 'text'));
        return null;
      case 'chat.sendMessage':
        if (a.keys.any((key) => key != 'text' && key != 'textBytes') ||
            a.containsKey('text') == a.containsKey('textBytes')) {
          throw _failure('invalid_arguments');
        }
        return await _host.chat.sendMessage(
          a.containsKey('textBytes')
              ? utf8.decode(_scriptBytes(a['textBytes']))
              : _string(a, 'text'),
        );
      case 'chat.insertMessage':
        return _messageJson(
          await _host.chat.insertMessage(
            _message(a['message']),
            beforeIndex: _integer(a, 'beforeIndex'),
          ),
        );
      case 'chat.updateMessage':
        return _messageJson(
          await _host.chat.updateMessage(
            _string(a, 'messageId'),
            _message(a['message']),
          ),
        );
      case 'chat.deleteMessage':
        await _host.chat.deleteMessage(_string(a, 'messageId'));
        return null;
      case 'chat.setMessageHidden':
        await _host.chat.setMessageHidden(
          _string(a, 'messageId'),
          _boolean(a, 'hidden'),
        );
        return null;
      case 'chat.selectSwipe':
        await _host.chat.selectSwipe(
          _string(a, 'messageId'),
          _integer(a, 'swipeIndex') ?? -1,
        );
        return null;
      case 'chat.addSwipe':
        await _host.chat.addSwipe(_string(a, 'messageId'), _string(a, 'text'));
        return null;
      case 'prompt.read':
        return _host.prompt.read(_string(a, 'key'));
      case 'prompt.set':
        await _host.prompt.set(_string(a, 'key'), _nullableString(a, 'text'));
        return null;
      case 'prompt.inject':
        if (a.containsKey('content') == a.containsKey('contentBytes')) {
          throw _failure('invalid_arguments');
        }
        await _host.prompt.inject(
          NyxPromptInjection(
            key: _string(a, 'key'),
            content: a.containsKey('contentBytes')
                ? utf8.decode(_scriptBytes(a['contentBytes']))
                : _string(a, 'content'),
            role: _nullableString(a, 'role') ?? 'system',
            position: NyxPromptPosition.values.byName(
              _nullableString(a, 'position') ?? 'beforePrompt',
            ),
            depth: _integer(a, 'depth') ?? 0,
            order: _integer(a, 'order') ?? 0,
            ephemeral: _boolean(a, 'ephemeral', true),
          ),
        );
        return null;
      case 'prompt.uninject':
        return _host.prompt.uninject(_string(a, 'key'));
      case 'prompt.hostConsumesEphemeral':
        return _host.prompt.hostConsumesEphemeral;
      case 'prompt.listInjections':
        return [
          for (final p in await _host.prompt.listInjections())
            {
              'key': p.key,
              'content': p.content,
              'role': p.role,
              'position': p.position.name,
              'depth': p.depth,
              'order': p.order,
              'ephemeral': p.ephemeral,
            },
        ];
      case 'regex.read':
        if (a.isNotEmpty) throw _failure('invalid_arguments');
        final direct = await _host.resources.regexRules();
        _check();
        if (direct != null) {
          return _encodeResourceDocument({
            'revision': _resourceRevision(direct, 'revision'),
            'rules': _list(direct, 'rules'),
          });
        }
        final selection = await _host.resources.selection();
        _check();
        if (!selection.containsKey('regexRules')) {
          throw _failure('unsupported');
        }
        return _encodeResourceDocument({
          'revision': _resourceRevision(selection, 'sessionRevision'),
          'rules': _list(selection, 'regexRules'),
        });
      case 'regex.replace':
        const fields = {'rules', 'rulesBytes', 'expectedRevision'};
        if (a.keys.any((key) => !fields.contains(key)) ||
            a.containsKey('rules') == a.containsKey('rulesBytes')) {
          throw _failure('invalid_arguments');
        }
        final revision = _resourceRevision(a, 'expectedRevision');
        final rules = a.containsKey('rulesBytes')
            ? _decodeResourceItems({'itemsBytes': a['rulesBytes']})
            : [
                for (final rule in _list(a, 'rules'))
                  Map<String, Object?>.of(_map(rule)),
              ];
        if (rules.length > NyxPluginResourceCollectionPorts.maxItems) {
          throw _failure('invalid_arguments');
        }
        await _host.resources.setSelection(
          {'regexRules': rules},
          expectedSessionRevision: revision,
        );
        _check();
        return null;
      case 'resource.importRaw':
        const fields = {'kind', 'fileName', 'bytesBytes'};
        if (a.keys.any((key) => !fields.contains(key))) {
          throw _failure('invalid_arguments');
        }
        final kind = switch (_string(a, 'kind')) {
          'character' => NyxPluginImportKind.character,
          'preset' => NyxPluginImportKind.preset,
          'worldbook' => NyxPluginImportKind.worldbook,
          'chat' => NyxPluginImportKind.chat,
          _ => throw _failure('invalid_arguments'),
        };
        final bytes = a['bytesBytes'];
        if (bytes is! List || bytes.isEmpty) {
          throw _failure('invalid_arguments');
        }
        if (bytes.length > NyxPluginImports.maxBytes) {
          throw _failure('response_too_large');
        }
        return _encodeJsonDocument(
          _host.imports.raw(
            kind: kind,
            name: _string(a, 'fileName'),
            bytes: _scriptBytes(bytes),
            scope: NyxResourceScope.global,
          ),
        );
      case 'characters.list':
        return _encodeJsonDocument(_host.characters.list());
      case 'characters.get':
        return _encodeJsonDocument(
          _host.characters.get(_string(a, 'idOrName')),
        );
      case 'characters.create':
        return _encodeJsonDocument(
          _host.characters.create(_string(a, 'name'), _map(a['character'])),
        );
      case 'characters.update':
        return _encodeJsonDocument(
          _host.characters.update(_string(a, 'idOrName'), _map(a['character'])),
        );
      case 'characters.delete':
        return _host.characters.delete(
          _string(a, 'idOrName'),
          deleteChats: _boolean(a, 'deleteChats', false),
        );
      case 'characters.import':
        return _encodeJsonDocument(
          _host.characters.import(_string(a, 'name'), _scriptBytes(a['bytes'])),
        );
      case 'models.list':
        return _host.models.list(
          baseUrl: _string(a, 'baseUrl'),
          apiKey: _string(a, 'apiKey'),
        );
      case 'models.providers':
        return _host.models.providers();
      case 'packages.list':
        return _host.packages.list();
      case 'packages.install':
        return _host.packages.install(
          _string(a, 'url'),
          expectedId: _nullableString(a, 'expectedId'),
        );
      case 'packages.update':
        return _host.packages.update(
          _string(a, 'id'),
          reinstall: _boolean(a, 'reinstall', false),
        );
      case 'packages.remove':
        return _host.packages.remove(_string(a, 'id'));
      case 'scripts.setInfo':
        return _encodeJsonDocument(
          _host.scripts.setInfo(_string(a, 'scriptId'), _string(a, 'info')),
        );
      case 'display.message':
        return _encodeJsonDocument(
          _host.display.message(_integer(a, 'index') ?? -1),
        );
      case 'scripts.read':
        return _encodeJsonDocument(_host.scripts.read(_string(a, 'scriptId')));
      case 'scripts.replace':
        return _encodeJsonDocument(
          _host.scripts.replace(_string(a, 'scriptId'), _list(a, 'trees')),
        );
      case 'worldbook.settings':
      case 'worldbook.settings.get':
      case 'resource.worldbook.settings':
      case 'resource.worldbook.settings.get':
        if (a.isNotEmpty) throw _failure('invalid_arguments');
        final selection = await _host.resources.selection();
        _check();
        if (!selection.containsKey('worldbookSettings')) {
          throw _failure('unsupported');
        }
        return {
          'sessionRevision': _resourceRevision(selection, 'sessionRevision'),
          'settings': _map(selection['worldbookSettings']),
        };
      case 'worldbook.settings.set':
      case 'resource.worldbook.settings.set':
        if (a.length != 2 ||
            !a.containsKey('settings') ||
            !a.containsKey('expectedSessionRevision')) {
          throw _failure('invalid_arguments');
        }
        final settings = _map(a['settings']);
        const fields = {
          'scanDepth',
          'characterBudget',
          'includeNames',
          'contextPercentage',
          'budgetCap',
          'maxRecursionSteps',
          'insertionStrategy',
          'useGroupScoring',
          'overflowAlert',
        };
        if (settings.keys.any((key) => !fields.contains(key)) ||
            settings.containsKey('includeNames') &&
                settings['includeNames'] is! bool ||
            settings.containsKey('useGroupScoring') &&
                settings['useGroupScoring'] is! bool ||
            settings.containsKey('overflowAlert') &&
                settings['overflowAlert'] is! bool ||
            settings.containsKey('scanDepth') &&
                settings['scanDepth'] is! int ||
            settings.containsKey('characterBudget') &&
                settings['characterBudget'] is! int ||
            settings.containsKey('contextPercentage') &&
                settings['contextPercentage'] is! int ||
            settings.containsKey('budgetCap') &&
                settings['budgetCap'] is! int ||
            settings.containsKey('maxRecursionSteps') &&
                settings['maxRecursionSteps'] is! int ||
            settings.containsKey('insertionStrategy') &&
                settings['insertionStrategy'] is! String) {
          throw _failure('invalid_arguments');
        }
        final revision = _resourceRevision(a, 'expectedSessionRevision');
        await _host.resources.setSelection(
          {'worldbookSettings': settings},
          expectedSessionRevision: revision,
        );
        _check();
        return null;
      case 'worldbook.names':
      case 'resource.worldbook.names':
        if (a.isNotEmpty) throw _failure('invalid_arguments');
        final catalog = await _host.resources.catalog(
          scope: NyxResourceScope.global,
        );
        _check();
        return {
          'names': [
            for (final resource in _list(catalog, 'resources'))
              if (_map(resource)['kind'] == 'worldbook')
                _string(_map(resource), 'name'),
          ],
          'catalogRevision': _resourceRevision(
            catalog,
            catalog['catalogRevision'] == null ? 'revision' : 'catalogRevision',
          ),
        };
      case 'worldbook.create':
      case 'worldbook.upsert':
        const fields = {'name', 'entries', 'expectedCatalogRevision'};
        if (a.keys.any((key) => !fields.contains(key))) {
          throw _failure('invalid_arguments');
        }
        final name = _resourceName(a);
        final catalogRevision = _resourceRevision(a, 'expectedCatalogRevision');
        final content = <String, Object?>{
          'name': name,
          'entries': [for (final entry in _list(a, 'entries')) _map(entry)],
        };
        final current = await _worldbookForWrite(name, catalogRevision);
        if (operation == 'worldbook.create' && current != null) {
          throw _failure('resource_conflict');
        }
        final NyxPluginResourceDocument document;
        if (current == null) {
          document = await _host.resources.create(
            NyxResourceKind.worldbook,
            content,
            scope: NyxResourceScope.global,
            expectedCatalogRevision: catalogRevision,
          );
        } else {
          document = await _host.resources.update(
            NyxResourceKind.worldbook,
            _string(current, 'id'),
            content,
            scope: NyxResourceScope.global,
            expectedRevision: _resourceRevision(current, 'revision'),
            expectedCatalogRevision: catalogRevision,
          );
        }
        _check();
        return _encodeResourceDocument(document.toJson());
      case 'worldbook.delete':
        if (a.keys.any(
          (key) => key != 'name' && key != 'expectedCatalogRevision',
        )) {
          throw _failure('invalid_arguments');
        }
        final name = _resourceName(a);
        final catalogRevision = _resourceRevision(a, 'expectedCatalogRevision');
        final current = await _worldbookForWrite(name, catalogRevision);
        if (current == null) return false;
        await _host.resources.delete(
          NyxResourceKind.worldbook,
          _string(current, 'id'),
          scope: NyxResourceScope.global,
          expectedRevision: _resourceRevision(current, 'revision'),
          expectedCatalogRevision: catalogRevision,
        );
        _check();
        return true;
      case 'preset.catalog':
        if (a.isNotEmpty) throw _failure('invalid_arguments');
        return _encodeResourceDocument(await _presetCatalog());
      case 'preset.create':
      case 'preset.update':
        const fields = {'name', 'preset', 'presetBytes', 'expectedRevision'};
        if (a.keys.any((key) => !fields.contains(key)) ||
            a.containsKey('preset') == a.containsKey('presetBytes')) {
          throw _failure('invalid_arguments');
        }
        final name = _resourceName(a);
        final revision = _resourceRevision(a, 'expectedRevision');
        final Map<String, Object?> content;
        try {
          content = a.containsKey('preset')
              ? _map(a['preset'])
              : _decodeResourceContent(a, key: 'presetBytes');
        } on ResourceCatalogException catch (error) {
          if (error.issue == ResourceCatalogIssue.corrupt) {
            throw _failure('invalid_arguments');
          }
          rethrow;
        }
        if (content.containsKey('name') && content['name'] != name) {
          throw _failure('invalid_arguments');
        }
        if (content.containsKey('revision')) {
          _resourceRevision(content, 'revision');
        }
        final preset = {...content, 'name': name};
        final NyxPluginResourceDocument document;
        if (operation == 'preset.create') {
          document = await _host.resources.create(
            NyxResourceKind.preset,
            preset,
            scope: NyxResourceScope.global,
            expectedCatalogRevision: revision,
          );
        } else {
          final current = await _presetForWrite(name, revision);
          if (current == null) throw _failure('resource_conflict');
          document = await _host.resources.update(
            NyxResourceKind.preset,
            _string(current, 'id'),
            preset,
            scope: NyxResourceScope.global,
            expectedRevision: _resourceRevision(current, 'revision'),
            expectedCatalogRevision: revision,
          );
        }
        _check();
        return _encodeResourceDocument(document.toJson());
      case 'preset.delete':
        if (a.keys.any((key) => key != 'name' && key != 'expectedRevision')) {
          throw _failure('invalid_arguments');
        }
        final name = _resourceName(a);
        final revision = _resourceRevision(a, 'expectedRevision');
        final current = await _presetForWrite(name, revision);
        if (current == null) return false;
        await _host.resources.delete(
          NyxResourceKind.preset,
          _string(current, 'id'),
          scope: NyxResourceScope.global,
          expectedRevision: _resourceRevision(current, 'revision'),
          expectedCatalogRevision: revision,
        );
        _check();
        return true;
      case 'personas.current':
        return _encodeJsonDocument(_host.personas.current());
      case 'personas.catalog':
        return _encodeJsonDocument(_host.personas.catalog());
      case 'personas.list':
        return _encodeJsonDocument(
          _host.personas.list(scope: _personaScope(a)),
        );
      case 'personas.get':
        return _encodeJsonDocument(
          _host.personas.get(_string(a, 'idOrName'), scope: _personaScope(a)),
        );
      case 'personas.create':
        return _encodeJsonDocument(
          _host.personas.create(
            _map(a['persona']),
            isDefault: _boolean(a, 'isDefault', false),
            expectedRevision: _nullableInteger(a, 'expectedRevision'),
          ),
        );
      case 'personas.update':
        return _encodeJsonDocument(
          _host.personas.update(
            _string(a, 'idOrName'),
            _map(a['persona']),
            isDefault: _boolean(a, 'isDefault', false),
            expectedRevision: _nullableInteger(a, 'expectedRevision'),
          ),
        );
      case 'personas.delete':
        return _host.personas.delete(
          _string(a, 'idOrName'),
          expectedRevision: _nullableInteger(a, 'expectedRevision'),
        );
      case 'persona.default.set':
        if (a.keys.any((key) => key != 'name' && key != 'expectedRevision')) {
          throw _failure('invalid_arguments');
        }
        return _encodeJsonDocument(
          _host.personas.setDefault(
            _nullableString(a, 'name'),
            expectedRevision: _resourceRevision(a, 'expectedRevision'),
          ),
        );
      case 'personas.setDefault':
        return _encodeJsonDocument(
          _host.personas.setDefault(
            _nullableString(a, 'idOrName'),
            expectedRevision: _nullableInteger(a, 'expectedRevision'),
          ),
        );
      case 'personas.setSession':
        return _encodeJsonDocument(
          _host.personas.setSession(_nullableString(a, 'idOrName')),
        );
      case 'personas.importAvatar':
        final bytes = _decodeImageBytes(
          a,
          bytesKey: 'bytes',
          base64Key: 'base64',
          required: true,
        )!;
        final avatarId = await _host.personas.importAvatar(bytes);
        _check();
        return avatarId;
      default:
        return _otherData(operation, a);
    }
  }

  NyxPluginMacroRegistrationPorts get _macroRegistrationPorts =>
      NyxPluginMacroRegistrationPorts.forHost(_host) ??
      (throw _failure('unsupported'));

  NyxPluginButtonPorts get _buttonPorts =>
      NyxPluginButtonPorts.forHost(_host) ?? (throw _failure('unsupported'));

  Future<Object> _encodeJsonDocument(Future<Object?> value) async {
    final document = await value;
    _check();
    return _bytes.encode(utf8.encode(jsonEncode(document)));
  }

  Future<Map<String, Object?>?> _worldbookForWrite(
    String name,
    int expectedCatalogRevision,
  ) async {
    final catalog = await _host.resources.catalog(scope: NyxResourceScope.global);
    _check();
    if (_resourceRevision(catalog, 'catalogRevision') != expectedCatalogRevision) {
      throw _failure('resource_conflict');
    }
    final matches = _list(catalog, 'resources')
        .map(_map)
        .where((item) => item['kind'] == 'worldbook' && item['name'] == name)
        .toList();
    if (matches.length > 1) throw _failure('resource_conflict');
    return matches.firstOrNull;
  }

  Future<Map<String, Object?>> _presetCatalog() async {
    final catalog = await _host.resources.catalog(scope: NyxResourceScope.global);
    _check();
    final presets = _list(catalog, 'resources')
        .map(_map)
        .where((item) => item['kind'] == 'preset');
    return {
      'revision': _resourceRevision(catalog, 'catalogRevision'),
      'defaultPresetId': catalog['defaultPresetId'],
      'items': [
        for (final preset in presets)
          {
            'id': _string(preset, 'id'),
            'name': _string(preset, 'name'),
            'revision': _resourceRevision(preset, 'revision'),
          },
      ],
    };
  }

  Future<Map<String, Object?>?> _presetForWrite(
    String name,
    int expectedRevision,
  ) async {
    final catalog = await _presetCatalog();
    if (catalog['revision'] != expectedRevision) {
      throw _failure('resource_conflict');
    }
    final matches = [
      for (final item in _list(catalog, 'items'))
        if (_map(item)['name'] == name) _map(item),
    ];
    if (matches.length > 1) throw _failure('resource_conflict');
    return matches.firstOrNull;
  }

  Future<Object?> _tables(String operation, Map<String, Object?> a) async {
    switch (operation) {
      case 'tables.read':
        return _host.tables.read(_string(a, 'table'));
      case 'tables.replace':
        await _host.tables.replace(_string(a, 'table'), [
          for (final row in _list(a, 'rows')) _map(row),
        ]);
        return null;
      case 'tables.snapshot':
        return _tableJson(await _host.tables.snapshot(_string(a, 'table')));
      case 'tables.openManager':
        return _longOperation(a, () async {
          await _host.tables.openManager();
          return null;
        });
      case 'tables.review':
        final draft = _draft(a['draft'], _host.sessionId);
        return _longOperation(
          a,
          () async => _tableJson(await _host.tables.review(draft)),
        );
      default:
        throw _failure('unsupported');
    }
  }

  Object? _generation(String operation, Map<String, Object?> a) {
    if (operation == 'generation.request') {
      final prompt = _string(a, 'prompt');
      final maxChatHistory = _integer(a, 'maxChatHistory');
      if (maxChatHistory != null && maxChatHistory < 0) {
        throw _failure('invalid');
      }
      return _longOperation(
        a,
        () => maxChatHistory == null
            ? _host.generation.request(prompt)
            : _host.generation.requestSession(
                prompt,
                maxChatHistory: maxChatHistory,
              ),
      );
    }
    final data = a['request'] == null ? a : _map(a['request']);
    final token = NyxPluginCancellationToken();
    final detailedStream =
        operation == 'generation.streamRawDetailed' ||
        operation == 'generation.runTools' && _boolean(a, 'stream', false);
    final streamId = detailedStream ? _string(a, 'taskId') : null;
    final request = NyxRawGenerationRequest(
      systemPrompt: _nullableString(data, 'systemPrompt'),
      messages: [
        for (final message
            in data['messages'] == null
                ? const <Object?>[]
                : _list(data, 'messages'))
          _message(message),
      ],
      stream: operation == 'generation.streamRaw',
      maxTokens: _integer(data, 'maxTokens'),
      jsonSchema: data['jsonSchema'] == null && data['json_schema'] == null
          ? null
          : _map(data['jsonSchema'] ?? data['json_schema']),
      tools: [
        for (final tool
            in data['tools'] == null ? const <Object?>[] : _list(data, 'tools'))
          _map(tool),
      ],
      toolChoice: data['toolChoice'] ?? data['tool_choice'],
      cancellationToken: token,
      onTextDelta: detailedStream
          ? (delta) => _send({
              'type': 'generation.delta',
              'id': streamId,
              'delta': delta,
            })
          : null,
      onReasoningDelta: detailedStream
          ? (delta) => _send({
              'type': 'generation.reasoning',
              'id': streamId,
              'delta': delta,
            })
          : null,
    );
    if (operation == 'generation.runTools') {
      return _runToolGeneration(a, request);
    }
    if (operation == 'generation.requestRawDetailed' ||
        operation == 'generation.streamRawDetailed') {
      return _longOperation(
        a,
        () async =>
            (await _host.generation.requestRawDetailed(request))?.toJson(),
        cancel: token.cancel,
      );
    }
    if (operation == 'generation.requestRaw') {
      return _longOperation(
        a,
        () => _host.generation.requestRaw(request),
        cancel: token.cancel,
      );
    }
    if (operation != 'generation.streamRaw') throw _failure('unsupported');
    final id = _string(a, 'taskId');
    final task = _newTask(id, cancel: token.cancel)..streaming = true;
    try {
      final subscription = _host.generation
          .streamRaw(request)
          .listen(
            (delta) {
              if (!identical(_tasks[id], task)) return;
              task.subscription?.pause();
              unawaited(
                _send({'type': 'generation.delta', 'id': id, 'delta': delta})
                    .then(
                      (_) {
                        if (identical(_tasks[id], task)) {
                          task.subscription?.resume();
                        }
                      },
                      onError: (Object error, StackTrace _) {
                        _finishGenerationStream(id, task, error: error);
                      },
                    ),
              );
            },
            onError: (Object error, StackTrace _) =>
                _finishGenerationStream(id, task, error: error),
            onDone: () => _finishGenerationStream(id, task),
          );
      task.subscription = subscription;
      if (!identical(_tasks[id], task)) unawaited(subscription.cancel());
    } on Object catch (error) {
      _finishGenerationStream(id, task, error: error);
    }
    return {'id': id};
  }

  void _finishGenerationStream(String id, _ScriptTask task, {Object? error}) {
    if (!identical(_tasks[id], task)) return;
    _tasks.remove(id);
    if (error != null) task.cancel?.call();
    final subscription = task.subscription;
    if (subscription != null) {
      unawaited(subscription.cancel().catchError((Object _) {}));
    }
    _sendQuiet({
      'type': error == null ? 'generation.done' : 'generation.error',
      'id': id,
      if (error != null) 'error': _errorJson(error),
    });
  }

  Future<Object?> _otherData(String operation, Map<String, Object?> a) async {
    switch (operation) {
      case 'storage.get':
        return _host.storage.get(_string(a, 'key'));
      case 'storage.read':
        return _host.storage.read();
      case 'storage.set':
        await _host.storage.set(_string(a, 'key'), _string(a, 'value'));
        return null;
      case 'storage.delete':
        await _host.storage.delete(_string(a, 'key'));
        return null;
      case 'settings.fields':
        return [for (final f in _host.settings.fields) f.toJson()];
      case 'settings.get':
        return _host.settings.get<Object?>(_string(a, 'key'));
      case 'settings.read':
        return _host.settings.read();
      case 'settings.set':
        await _host.settings.set<Object?>(_string(a, 'key'), a['value']);
        return null;
      case 'resources.read':
        final r = await _host.resources.read();
        return {
          'worldbookEntries': r.worldbookEntries,
          'regexState': r.regexState,
        };
      case 'resources.requestOverrides':
        await _host.resources.requestOverrides(_map(a['overrides']));
        return null;
      case 'files.read':
        final file = await _host.files.read(_string(a, 'path'));
        if (file == null) return null;
        final bytes = file['bytes'];
        if (bytes is! List<int>) throw _failure('invalid_response');
        return {...file, 'bytes': _bytes.encode(bytes)};
      case 'files.write':
        return _host.files.write(
          _string(a, 'path'),
          _scriptBytes(a['bytes']),
          mimeType:
              _nullableString(a, 'mimeType') ?? 'application/octet-stream',
        );
      case 'files.delete':
        return _host.files.delete(_string(a, 'path'));
      case 'files.readAsset':
        final bytes = await _host.files.readAsset(_string(a, 'path'));
        _check();
        return _bytes.encode(bytes);
      case 'network.request':
        final headers = _optionalMap(a, 'headers');
        if (headers.values.any((value) => value is! String) ||
            (a['body'] != null && a['bodyBytes'] != null)) {
          throw _failure('invalid_arguments');
        }
        final r = await _host.network.request(
          NyxPluginNetworkRequest(
            uri: Uri.parse(_string(a, 'uri')),
            method: NyxPluginHttpMethod.values.byName(
              (_nullableString(a, 'method') ?? 'get').toLowerCase(),
            ),
            headers: headers.cast<String, String>(),
            body: a['bodyBytes'] == null
                ? _nullableString(a, 'body')
                : utf8.decode(_scriptBytes(a['bodyBytes'])),
            cancellationToken:
                (Zone.current[_scriptTaskZone] as _ScriptTask?)?.cancellation,
          ),
        );
        _check();
        return {
          'statusCode': r.statusCode,
          if (r.body.length <= 32 * 1024)
            'body': r.body
          else
            'bodyBytes': _bytes.encode(utf8.encode(r.body)),
          'headers': r.headers,
        };
      default:
        return _tables(operation, a);
    }
  }
}

NyxVariableScope _scope(Map<String, Object?> a) =>
    NyxVariableScope.values.byName(_nullableString(a, 'scope') ?? 'chat');

NyxPersonaScope _personaScope(Map<String, Object?> a) =>
    NyxPersonaScope.values.byName(_nullableString(a, 'scope') ?? 'global');

String _resourceName(Map<String, Object?> args) {
  final name = _string(args, 'name');
  if (name.trim().isEmpty || name.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
    throw _failure('invalid_arguments');
  }
  return name;
}

NyxPluginMessage _message(Object? value) {
  final a = _map(value);
  return NyxPluginMessage(
    id: _string(a, 'id'),
    role: _string(a, 'role'),
    text: _string(a, 'text'),
    swipeIndex: _integer(a, 'swipeIndex') ?? 0,
    hidden: _boolean(a, 'hidden', false),
    swipes: a['swipes'] == null ? const [] : _list(a, 'swipes').cast<String>(),
    toolCalls: a['toolCalls'] == null
        ? const []
        : [for (final call in _list(a, 'toolCalls')) _map(call)],
    toolCallId: _nullableString(a, 'toolCallId'),
    toolName: _nullableString(a, 'toolName'),
    providerParts: a['providerParts'] == null
        ? const []
        : [for (final part in _list(a, 'providerParts')) _map(part)],
  );
}

Map<String, Object?> _messageJson(NyxPluginMessage m) => {
  'id': m.id,
  'role': m.role,
  'text': m.text,
  'swipeIndex': m.swipeIndex,
  'hidden': m.hidden,
  'swipes': m.swipes,
  if (m.toolCalls.isNotEmpty) 'toolCalls': m.toolCalls,
  if (m.toolCallId != null) 'toolCallId': m.toolCallId,
  if (m.toolName != null) 'toolName': m.toolName,
  if (m.providerParts.isNotEmpty) 'providerParts': m.providerParts,
};

Map<String, Object?>? _tableJson(TableDocument? table) {
  if (table == null) return null;
  final schema = table.schema;
  return {
    'sessionId': table.sessionId,
    'tableId': table.tableId,
    'revision': table.revision,
    'schema': {
      'id': schema.id,
      'name': schema.name,
      'columns': [
        for (final column in schema.columns)
          {
            'id': column.id,
            'name': column.name,
            'type': column.type.name,
            'defaultValue': column.defaultValue,
            'required': column.required,
            'unique': column.unique,
          },
      ],
      'primaryKeyColumn': schema.primaryKeyColumn,
      'promptTemplate': schema.promptTemplate,
      'injectionPosition': schema.injectionPosition.name,
      'injectionDepth': schema.injectionDepth,
      'injectionOrder': schema.injectionOrder,
      'tokenBudget': schema.tokenBudget,
      'enabled': schema.enabled,
    },
    'rows': [
      for (final row in table.rows)
        {
          'rowId': row.rowId,
          'cells': row.cells,
          'sourceMessageId': row.sourceMessageId,
          'sourceSwipeIndex': row.sourceSwipeIndex,
          'updatedAt': row.updatedAt.toUtc().toIso8601String(),
        },
    ],
  };
}

TableExtractionDraft _draft(Object? value, String sessionId) {
  final data = _map(value);
  final suppliedSession = _nullableString(data, 'sessionId');
  if (suppliedSession != null && suppliedSession != sessionId) {
    throw _failure('invalid_arguments');
  }
  final operations = _list(data, 'operations');
  if (operations.isEmpty || operations.length > 4096) {
    throw _failure('invalid_arguments');
  }
  TableBatchOp operation(Object? value) {
    final op = _map(value);
    return switch (_string(op, 'kind')) {
      'insertRow' => TableBatchOp.insertRow(
        rowId: _nullableString(op, 'rowId'),
        cells: _map(op['cells']),
        sourceMessageId: _nullableString(op, 'sourceMessageId'),
        sourceSwipeIndex: _integer(op, 'sourceSwipeIndex'),
      ),
      'updateCell' => TableBatchOp.updateCell(
        rowId: _string(op, 'rowId'),
        columnId: _string(op, 'columnId'),
        value: op['value'],
      ),
      'updateRow' => TableBatchOp.updateRow(
        rowId: _string(op, 'rowId'),
        cells: _map(op['cells']),
      ),
      'deleteRow' => TableBatchOp.deleteRow(rowId: _string(op, 'rowId')),
      _ => throw _failure('invalid_arguments'),
    };
  }

  return TableExtractionDraft(
    id: _string(data, 'id'),
    sessionId: sessionId,
    tableId: _string(data, 'tableId'),
    expectedRevision: _integer(data, 'expectedRevision') ?? -1,
    operations: operations.map(operation),
    sourceMessageId: _nullableString(data, 'sourceMessageId'),
    sourceSwipeIndex: _integer(data, 'sourceSwipeIndex'),
    sourceCandidateValue: _nullableString(data, 'sourceCandidateValue'),
    sourceCandidateId: _nullableString(data, 'sourceCandidateId'),
    sourceSessionRevision: _integer(data, 'sourceSessionRevision'),
  );
}
