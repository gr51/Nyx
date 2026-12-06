// 将通用脚本的数据、变量、生成和表格调用映射到现有会话 SDK。
part of 'nyx_plugin_script_bridge.dart';

extension _ScriptData on NyxPluginScriptBridge {
  Future<Object?> _data(String operation, Map<String, Object?> a) async {
    switch (operation) {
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
      case 'chat.readMessages':
        return [
          for (final m in await _host.chat.readMessages(
            limit: _integer(a, 'limit') ?? 100,
          ))
            _messageJson(m),
        ];
      case 'chat.setDraft':
        await _host.chat.setDraft(_string(a, 'text'));
        return null;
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
        await _host.prompt.inject(
          NyxPromptInjection(
            key: _string(a, 'key'),
            content: _string(a, 'content'),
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
      default:
        return _otherData(operation, a);
    }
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
      return _longOperation(a, () => _host.generation.request(prompt));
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
