// 协调插件对模型列表、显示消息、脚本树与会话消息流读取的访问。
part of 'chat_native_plugin_host.dart';

extension _ChatNativePluginQueries on ChatNativePluginHost {
  Future<List<String>> _hostListModels(
    NyxPluginAccess access, {
    required String baseUrl,
    required String apiKey,
  }) async {
    _check(access);
    final models = await connections.fetchModels(
      baseUrl: baseUrl,
      apiKey: apiKey,
    );
    _check(access);
    return List.unmodifiable(models);
  }

  Future<Map<String, Object?>> _hostReadDisplayedMessage(
    NyxPluginAccess access,
    int messageIndex,
  ) async {
    _check(access);
    final session = model.currentSession!;
    final record = session.messageStream.messages[messageIndex];
    final entry = session.messageStream
        .projectEntries()
        .where((item) => item.record.id == record.id)
        .firstOrNull;
    final key = record.isOpening
        ? ChatDisplayText.openingKey(session.id)
        : entry == null || entry.turn == null
        ? ChatDisplayText.rowKey(session.id, record.id)
        : entry.isUserSide
        ? ChatDisplayText.userKey(session.id, entry.turn!.state.id)
        : ChatDisplayText.replyKey(session.id, entry.turn!.state.id);
    final rawText = record.isOpening ? session.openingText : record.mes;
    final displayed =
        display?.of(key, rawText, sessionId: session.id) ?? rawText;
    return {
      'message_id': messageIndex,
      'key': key,
      'text': rawText,
      'displayed': displayed,
      'role': record.role.value,
      'hidden': record.hidden,
    };
  }

  Future<Map<String, Object?>> _hostReadScript(
    NyxPluginAccess access,
    String scriptId,
  ) async {
    _check(access);
    final owner = scriptPorts;
    if (owner == null) throw UnsupportedError('宿主未提供脚本端口');
    final result = await owner.readScript(access, scriptId);
    _check(access);
    return result;
  }

  Future<Map<String, Object?>> _hostReplaceScriptTrees(
    NyxPluginAccess access,
    String scriptId,
    List<Object?> trees,
  ) async {
    _check(access);
    final owner = scriptPorts;
    if (owner == null) throw UnsupportedError('宿主未提供脚本端口');
    final result = await owner.replaceScriptTrees(access, scriptId, trees);
    _check(access);
    return result;
  }

  Future<Map<String, Object?>> _hostReplaceScriptInfo(
    NyxPluginAccess access,
    String scriptId,
    String info,
  ) async {
    _check(access);
    final owner = scriptPorts;
    if (owner is! NyxPluginScriptMetadataPorts) {
      throw UnsupportedError('宿主未提供脚本元数据写入');
    }
    final result = await (owner as NyxPluginScriptMetadataPorts)
        .replaceScriptInfo(access, scriptId, info);
    _check(access);
    return result;
  }

  Future<List<Map<String, Object?>>> _hostListModelProviders(
    NyxPluginAccess access,
  ) async {
    _check(access);
    final catalog = await connections.loadConfiguration();
    _check(access);
    return [
      for (final provider in catalog.providers)
        {'id': provider.id, 'name': provider.name},
    ];
  }

  int _hostReadConversationRevision(NyxPluginAccess access) {
    _check(access);
    return model.currentSession!.revision;
  }

  Future<Map<String, Object?>> _hostReadConversation(NyxPluginAccess access) {
    _require(access, 'chat.read');
    return readPluginConversation(access);
  }

  Future<Map<String, Object?>> _hostCommitConversation(
    NyxPluginAccess access, {
    required int expectedRevision,
    required String operationId,
    required Map<String, Object?> change,
  }) {
    _require(access, 'chat.write');
    return commitPluginConversation(
      access,
      expectedRevision: expectedRevision,
      operationId: operationId,
      change: change,
    );
  }

  Future<Map<String, Object?>> _hostReadConversationHistory(
    NyxPluginAccess access,
    String id,
  ) {
    _require(access, 'chat.read');
    return readPluginConversationHistory(access, id);
  }

  Future<List<NyxPluginMessage>> _hostReadMessages(
    NyxPluginAccess access, {
    required int limit,
    int offset = 0,
  }) async {
    _check(access);
    return _readMessagePage(limit: limit, offset: offset);
  }

  Future<List<NyxPluginMessage>> _hostReadMessagePage(
    NyxPluginHostContext plugin, {
    required int limit,
    int offset = 0,
  }) async {
    _checkPluginContext(plugin);
    return _readMessagePage(limit: limit, offset: offset);
  }

  List<NyxPluginMessage> _readMessagePage({
    required int limit,
    required int offset,
  }) {
    RangeError.checkValueInInterval(limit, 1, 4096, 'limit');
    RangeError.checkNotNegative(offset, 'offset');
    final messages = model.currentSession!.messageStream.messages;
    final end = (messages.length - offset).clamp(0, messages.length);
    final start = (end - limit).clamp(0, end);
    return List.unmodifiable([
      for (final message in messages.getRange(start, end))
        NyxPluginMessage(
          id: message.id,
          role: message.role.value,
          text: message.mes,
          swipeIndex: message.swipeId,
          hidden: message.hidden,
          swipes: message.swipes,
        ),
    ]);
  }

  Future<void> _hostSetDraft(NyxPluginAccess access, String text) async {
    _check(access);
    if (text.length > ChatNativePluginHost.maxDraftLength) {
      throw const FormatException('草稿过长');
    }
    model.setDraft(text);
  }

  Future<bool> _hostSendMessage(NyxPluginAccess access, String text) async {
    _check(access);
    final trimmed = text.trim();
    if (trimmed.isEmpty || text.length > ChatNativePluginHost.maxDraftLength) {
      throw const FormatException('消息内容无效或过长');
    }
    // 卡片点击前常紧跟授权/会话设置写盘；短等待过渡态落盘后再判定是否真正 busy。
    if (!model.canSend && !model.busy) {
      for (var i = 0; i < 20 && !model.canSend && !model.busy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        _check(access);
      }
    }
    if (!model.canSend) {
      throw const NyxPluginRpcException('busy');
    }
    final sent = model.send(trimmed);
    if (!sent) {
      throw const NyxPluginRpcException('busy');
    }
    return true;
  }
}

mixin _ChatNativePluginQueryPortsMixin on _ChatNativePluginHostBase {
  ChatNativePluginHost get _h => this as ChatNativePluginHost;

  Future<List<String>> listModels(
    NyxPluginAccess access, {
    required String baseUrl,
    required String apiKey,
  }) => _h._hostListModels(access, baseUrl: baseUrl, apiKey: apiKey);

  Future<Map<String, Object?>> readDisplayedMessage(
    NyxPluginAccess access,
    int messageIndex,
  ) => _h._hostReadDisplayedMessage(access, messageIndex);

  Future<Map<String, Object?>> readScript(
    NyxPluginAccess access,
    String scriptId,
  ) => _h._hostReadScript(access, scriptId);

  Future<Map<String, Object?>> replaceScriptTrees(
    NyxPluginAccess access,
    String scriptId,
    List<Object?> trees,
  ) => _h._hostReplaceScriptTrees(access, scriptId, trees);

  Future<Map<String, Object?>> replaceScriptInfo(
    NyxPluginAccess access,
    String scriptId,
    String info,
  ) => _h._hostReplaceScriptInfo(access, scriptId, info);

  Future<List<Map<String, Object?>>> listModelProviders(
    NyxPluginAccess access,
  ) => _h._hostListModelProviders(access);

  int readConversationRevision(NyxPluginAccess access) =>
      _h._hostReadConversationRevision(access);

  Future<Map<String, Object?>> readConversation(NyxPluginAccess access) =>
      _h._hostReadConversation(access);

  Future<Map<String, Object?>> commitConversation(
    NyxPluginAccess access, {
    required int expectedRevision,
    required String operationId,
    required Map<String, Object?> change,
  }) => _h._hostCommitConversation(
    access,
    expectedRevision: expectedRevision,
    operationId: operationId,
    change: change,
  );

  Future<Map<String, Object?>> readConversationHistory(
    NyxPluginAccess access,
    String sessionId,
  ) => _h._hostReadConversationHistory(access, sessionId);

  Future<List<NyxPluginMessage>> readMessages(
    NyxPluginAccess access, {
    int limit = 20,
  }) => _h._hostReadMessages(access, limit: limit);

  Future<List<NyxPluginMessage>> readMessagePage(
    NyxPluginHostContext plugin, {
    int offset = 0,
    required int limit,
  }) => _h._hostReadMessagePage(plugin, offset: offset, limit: limit);

  Future<void> setDraft(NyxPluginAccess access, String text) =>
      _h._hostSetDraft(access, text);

  Future<bool> sendMessage(NyxPluginAccess access, String text) =>
      _h._hostSendMessage(access, text);
}
