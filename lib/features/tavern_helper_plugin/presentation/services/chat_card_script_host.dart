// 将获准的角色卡脚本连接到当前会话，按真实消息候选归属校验并持久化有界写入。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/core/platform/compatibility/compatibility_script_lease.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/chat_resources/data/services/st_worldbook_exporter.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart'
    show NyxPromptInjection, NyxPromptPosition;
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_native_host_bridge.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_protocol.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_native_rpc_adapter.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_resource_dto_mapper.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/message_api_mapper.dart';

import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_candidate_identity.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_resource_selection.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/repositories/card_storage_repository.dart';
import 'package:nyx/features/stories/domain/services/chat_card_structural_plan.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_failure.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_patch.dart';
import 'package:nyx/features/stories/domain/variables/session_variable_writer.dart';
import 'package:nyx/features/stories/domain/variables/variable_address.dart';
import 'package:nyx/features/stories/domain/variables/variable_values.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_session_settings_token.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_event_adapter.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_event_hub.dart'
    show ChatCardEventError, ChatCardEventException, ChatCardEventReport;
import 'package:nyx/features/stories/presentation/services/chat_card_generation_host.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_slash_commands.dart';
import 'chat_card_worldbook_patch.dart';
import 'chat_card_worldbook_reader.dart';

/// Atomic stable-message variable CAS owner callback. The default host
/// implementation uses the current ChatViewModel guarded stream owner.
typedef ChatCardMessageVariableWriter = Future<int?> Function(
  String sessionId,
  String messageId,
  int swipeId, {
  required int expectedRevision,
  required String opId,
  required Map<String, Object?> values,
  required bool Function() isCurrent,
  required Future<void> revoked,
});

/// Supplied by the application from the native request lease, never decoded
/// from [ChatCardScriptHost.dispatchTrusted]'s script parameters. [isCurrent]
/// must become false synchronously when the lease ends. [revoked] also wakes
/// work suspended in approval, planning, persistence or transport.
final class ChatCardScriptRequestContext implements TavernNativeRequestContext {
  const ChatCardScriptRequestContext({
    required this._messageIndex,
    required this._documentId,
    required this._isCurrent,
    required this._deadline,
    required this._revoked,
  }) : _nativeLease = null;

  /// Preserve the actual native authority for the approved generation route.
  ChatCardScriptRequestContext.fromLease({
    required int messageIndex,
    required CompatibilityScriptLease lease,
  }) : this._(
         messageIndex: messageIndex,
         documentId: lease.identity.documentLeaseId,
         isCurrent: lease.isCurrent,
         deadline: DateTime.now().add(lease.remainingTime),
         revoked: lease.ended.then<void>((_) {}),
         nativeLease: lease,
       );

  const ChatCardScriptRequestContext._({
    required this._messageIndex,
    required this._documentId,
    required this._isCurrent,
    required this._deadline,
    required this._revoked,
    required this._nativeLease,
  });

  @override
  int get messageIndex => _messageIndex;
  @override
  String get documentId => _documentId;
  @override
  bool Function() get isCurrent => _isCurrent;
  @override
  DateTime get deadline => _deadline;
  @override
  Future<void> get revoked => _revoked;
  @override
  CompatibilityScriptLease? get nativeLease => _nativeLease;

  final int _messageIndex;
  final String _documentId;
  final bool Function() _isCurrent;
  final DateTime _deadline;
  final Future<void> _revoked;
  final CompatibilityScriptLease? _nativeLease;
}

/// Exact immutable draft shown by trusted UI before a structural message write.
final class ChatCardStructuralRequestProposal {
  ChatCardStructuralRequestProposal._({
    required this.method,
    required this.expectedRevision,
    required List<String> affectedMessageIds,
    required List<String> beforeMessageIds,
    required List<String> afterMessageIds,
    required List<ChatCardStructuralMessageSummary> newMessages,
  }) : affectedMessageIds = List.unmodifiable(affectedMessageIds),
       beforeMessageIds = List.unmodifiable(beforeMessageIds),
       afterMessageIds = List.unmodifiable(afterMessageIds),
       newMessages = List.unmodifiable(newMessages);

  final String method;
  final int expectedRevision;
  final List<String> affectedMessageIds;
  final List<String> beforeMessageIds;
  final List<String> afterMessageIds;
  final List<ChatCardStructuralMessageSummary> newMessages;
}

final class ChatCardStructuralMessageSummary {
  const ChatCardStructuralMessageSummary({
    required this.role,
    required this.name,
    required this.hidden,
    required this.text,
    required this.swipeCount,
  });
  final String role;
  final String name;
  final bool hidden;
  final String text;
  final int swipeCount;
}

/// This host is tied to one activation, not merely a reusable session ID. The
/// caller supplies native document identity and a renderer lease; neither may
/// originate in the JavaScript request payload. No plugin grants are issued.
///
/// Supported chat.set fields: message_id, message, name, unchanged role,
/// is_hidden, swipe_id, and same-length swipes (candidate identity is positional).
/// data/extra may replace only the source's previously selected candidate.
/// Aligned swipes_data/swipes_info may echo other slots but cannot change them.
/// Source IDs, dates, envelope metadata and turn links remain document-owned.
/// Linked reply text changes require the owner to retain generation metadata;
/// otherwise they are rejected. Edited text loses its old MVU authorization.
///
/// Structural mutations require a separate trusted owner. The record-update
/// path cannot resize candidates or change stream order/length. Normalized
/// candidate maps cannot truthfully supply public-extra provenance.
final class ChatCardScriptHost implements TavernNativeHostBridge {
  ChatCardScriptHost({
    required this.chat,
    required bool Function() isCurrent,
    required this._isAuthorized,
    this.onGenerationRequest,
    this._generationCoordinator,
    this._enableStructuralWrites = false,
    this.confirmStructural,
    this.readScopedVariables,
    this.writeScopedVariables,
    ChatCardMessageVariableWriter? writeMessageVariables,
    this.confirmWorldbookReplace,
    this.onResourcesChanged,
    this.storageRepository,
    this.eventTransport,
    this.eventEpoch,
    this.prepareTimeout = const Duration(seconds: 5),
  }) : _isCurrent = isCurrent,
       _injectedWriteMessageVariables = writeMessageVariables,
       _session = chat.currentSession,
       _token = chat.captureSettings();

  final ChatViewModel chat;
  final bool Function() _isCurrent;
  final bool Function() _isAuthorized;
  final ChatSession? _session;
  final ChatSessionSettingsToken? _token;
  final CardStorageRepository? storageRepository;
  final ChatCardEventTransport? eventTransport;
  final int? eventEpoch;
  final Duration prepareTimeout;

  /// 延迟到首次使用时创建，以便把已保存按钮的事件名交给适配器作为可信宿主事件。
  late final ChatCardEventAdapter? _eventAdapter = _createEventAdapter(
    eventTransport,
    eventEpoch ?? chat.captureSettings()?.epoch,
    chat.currentSession?.id,
    _isCurrent,
    isSavedButtonEvent: _isSavedButtonEvent,
  );
  final ChatCardWorldbookConfirm? confirmWorldbookReplace;
  final ChatCardMessageVariableWriter? _injectedWriteMessageVariables;
  final _sessionVariableWriter = const SessionVariableWriter();

  final _eventDocuments = <String, ChatCardEventDocumentIdentity>{};

  static ChatCardEventAdapter? _createEventAdapter(
    ChatCardEventTransport? transport,
    int? epoch,
    String? sessionId,
    bool Function() isCurrent, {
    bool Function(String event)? isSavedButtonEvent,
  }) {
    if (transport == null || epoch == null || sessionId == null) return null;
    return ChatCardEventAdapter(
      sessionId: sessionId,
      epoch: epoch,
      isCurrent: isCurrent,
      deliver: transport,
      // 仅当前会话保存的按钮事件可以经可信入口广播。
      customHostEvent: isSavedButtonEvent,
    );
  }

  static int _nextStorageEpoch = 0;
  final int _storageEpoch = ++_nextStorageEpoch;
  Map<String, String> _localStorage = const {};
  Future<void>? _storagePreparation;
  Future<void> _storageWrites = Future<void>.value();
  int _storageRevision = 0;
  bool _storageReady = false;
  bool _storageNeedsReset = true;

  /// Reserved for future approved UI wiring; never invoked by this host.
  final Future<Object?> Function(String method, Map<String, Object?> params)?
  onGenerationRequest;

  /// Owned by this activation; [dispose] closes pending approvals and jobs.
  final ChatCardGenerationHost? _generationCoordinator;
  TavernNativeRpcAdapter? _nativeHostInstance;
  TavernNativeRpcAdapter get _nativeHost =>
      _nativeHostInstance ??= TavernNativeRpcAdapter(host: this);

  /// Availability only; every call still checks the session, source and lease.
  Map<String, Object> get nativeCapabilities => Map.unmodifiable({
    'state.persist': true,
    'chat.messages.get': 'partial',
    'chat.messages.set': 'partial',
    'chat.messages.create': _enableStructuralWrites && confirmStructural != null
        ? 'partial'
        : false,
    'chat.messages.delete': _enableStructuralWrites && confirmStructural != null
        ? 'partial'
        : false,
    'chat.messages.rotate': _enableStructuralWrites && confirmStructural != null
        ? 'partial'
        : false,
    'vars.get': 'partial',
    'vars.replace': 'partial',
    for (final scope in [
      'global',
      'character',
      'preset',
      'chat',
      'message',
      'script',
      'extension',
    ])
      'vars.read.$scope': switch (scope) {
        'global' => readScopedVariables != null ? 'partial' : false,
        'character' => _hasActiveVariableScope('character') ? 'partial' : false,
        'chat' => true,
        'message' => true,
        // Stored in the chat's own opaque metadata: real and durable, but the
        // table is chat- or frame-scoped rather than a global script registry.
        'preset' || 'script' || 'extension' => 'partial',
        _ => false,
      },
    for (final scope in [
      'global',
      'character',
      'preset',
      'chat',
      'message',
      'script',
      'extension',
    ])
      'vars.write.$scope': switch (scope) {
        'global' ||
        'character' => writeScopedVariables != null ? 'partial' : false,
        'chat' => true,
        'message' => writeMessageVariables != null,
        'preset' || 'script' || 'extension' => 'partial',
        _ => false,
      },
    'events.emit': _eventAdapter != null ? 'partial' : false,
    for (final method in ChatCardEventAdapter.methods)
      method: _eventAdapter != null ? 'partial' : false,
    // 注入只登记在本轮会话内存中，撤销或禁用即清空，不产生跨会话残留。
    'prompt.inject': true,
    // 按钮表按脚本归属保存在会话元数据里，写入仍经过会话 CAS 与权限检查。
    'script.buttons.set': true,
    'generation.start': _generationCoordinator != null ? 'partial' : false,
    'generation.raw': _generationCoordinator != null ? 'partial' : false,
    'generation.cancel': _generationCoordinator != null,
    // The executor is created per request inside this host, so every slash
    // command reaches the same session, structural and generation owners.
    'commands.execute': 'partial',
    'character.get': 'partial',
    'persona.get': chat.currentSession?.persona != null ? 'partial' : false,
    'preset.get': chat.resources != null ? 'partial' : false,
    'session.resources': true,
    for (final name in ['get', 'entries', 'character'])
      'resource.worldbook.$name': chat.resources != null ? 'partial' : false,
    'resource.worldbook.settings': 'partial',
    // Field writes require the existing explicit write grant and confirmation;
    // transport staging adds no global resource permission.
    'resource.worldbook.replace':
        chat.resources != null &&
            _token != null &&
            confirmWorldbookReplace != null
        ? 'partial'
        : false,
    'resource.worldbook.globalNames': chat.resources != null
        ? 'partial'
        : false,
    'resource.worldbook.names':
        _worldbookReader != null && !_worldbooksInvalidated ? 'partial' : false,
    'resource.worldbook.characterNames':
        _worldbookReader != null && !_worldbooksInvalidated ? 'partial' : false,
    'resource.worldbook.chatName':
        _worldbookReader != null && !_worldbooksInvalidated ? 'partial' : false,
    for (final name in ['set', 'remove', 'clear', 'reset'])
      'storage.entries.$name': storageRepository != null,
  });

  static const _nativeMethods = <String, String>{
    'state.flush': 'state.persist',
    'chat.get': 'chat.messages.get',
    'chat.set': 'chat.messages.set',
    'chat.create': 'chat.messages.create',
    'chat.delete': 'chat.messages.delete',
    'chat.rotate': 'chat.messages.rotate',
    'vars.set': 'vars.replace',
    'vars.replace': 'vars.replace',
    'vars.get': 'vars.get',
    'worldbook.get': 'resource.worldbook.get',
    'worldbook.replace': 'resource.worldbook.replace',
    'worldbook.entries': 'resource.worldbook.entries',
    'worldbook.character': 'resource.worldbook.character',
    'worldbook.settings': 'resource.worldbook.settings',
    'worldbook.globalNames': 'resource.worldbook.globalNames',
    'worldbook.names': 'resource.worldbook.names',
    'worldbook.characterNames': 'resource.worldbook.characterNames',
    'worldbook.chatName': 'resource.worldbook.chatName',
    'character.get': 'character.get',
    'persona.get': 'persona.get',
    'preset.get': 'preset.get',
    'session.resources': 'session.resources',
    'events.subscribe': 'event.subscribe',
    'events.unsubscribe': 'event.unsubscribe',
    'events.emit': 'event.emit',
    'events.emitAndWait': 'event.emitAndWait',
    'events.ack': 'event.ack',
    'prompt.inject': 'prompt.inject',
    'script.buttons.set': 'script.buttons.set',
    'slash.trigger': 'commands.execute',
    'generate.start': 'generation.start',
    'generate.raw': 'generation.raw',
    'generate.cancel': 'generation.cancel',
    'storage.set': 'storage.entries.set',
    'storage.remove': 'storage.entries.remove',
    'storage.clear': 'storage.entries.clear',
    'storage.reset': 'storage.entries.reset',
  };

  @override
  Set<String> get supportedNativeMethods {
    if (!_current()) return const {};
    final capabilities = nativeCapabilities;
    return Set.unmodifiable(
      _nativeMethods.values.where(
        (method) =>
            capabilities[method] == true || capabilities[method] == 'partial',
      ),
    );
  }

  Future<Object?> dispatchNativeTrusted(
    String method,
    Map<String, Object?> params, {
    required ChatCardScriptRequestContext request,
  }) async {
    if (!_current(request.isCurrent) ||
        !DateTime.now().isBefore(request.deadline)) {
      throw StateError('unavailable');
    }
    try {
      return await _nativeHost.dispatch(method, params, request: request);
    } on TavernFailure catch (failure) {
      throw StateError(failure.code.name);
    }
  }

  @override
  Future<Object?> dispatchNative(
    String method,
    Map<String, Object?> params, {
    required TavernNativeRequestContext request,
    required TavernWriteLease lease,
  }) {
    lease.check();
    if (!supportedNativeMethods.contains(method)) {
      throw StateError('unavailable');
    }
    final call = _operationCall(method, params);
    final scoped = ChatCardScriptRequestContext._(
      messageIndex: request.messageIndex,
      documentId: request.documentId,
      isCurrent: () => lease.isCurrent && request.isCurrent(),
      deadline: request.deadline,
      revoked: request.revoked,
      nativeLease: request.nativeLease,
    );
    return _dispatchWithLease(call.$1, call.$2, request: scoped);
  }

  static (String, Map<String, Object?>) _operationCall(
    String method,
    Map<String, Object?> params,
  ) {
    final matches = _nativeMethods.entries.where(
      (entry) => entry.value == method,
    );
    final operation = switch (method) {
      'vars.replace' => 'vars.replace',
      'vars.get' => 'vars.get',
      'resource.worldbook.globalNames' => 'worldbook.globalNames',
      'resource.worldbook.names' => 'worldbook.names',
      'resource.worldbook.characterNames' => 'worldbook.characterNames',
      'resource.worldbook.chatName' => 'worldbook.chatName',
      'character.get' => 'character.get',
      'persona.get' => 'persona.get',
      'preset.get' => 'preset.get',
      'session.resources' => 'session.resources',
      'event.subscribe' => 'event.subscribe',
      'event.unsubscribe' => 'event.unsubscribe',
      'event.emit' => 'event.emit',
      'event.emitAndWait' => 'event.emitAndWait',
      'event.ack' => 'event.ack',
      _ when matches.isNotEmpty => matches.first.key,
      _ => throw StateError('unavailable'),
    };
    final input = Map<String, Object?>.of(params);
    final key = operation == 'chat.set'
        ? 'patches'
        : operation == 'chat.create'
        ? 'drafts'
        : null;
    if (key != null) {
      if (!input.containsKey(key) || input.containsKey('messages')) {
        throw StateError('invalid');
      }
      input['messages'] = input.remove(key);
    }
    return (operation, input);
  }

  static (String, Map<String, Object?>) _nativeCall(
    String method,
    Map<String, Object?> params,
  ) {
    final native = _nativeMethods[method];
    if (native == null) return (method, params);
    final input = Map<String, Object?>.of(params);
    final key = method == 'chat.set'
        ? 'patches'
        : method == 'chat.create'
        ? 'drafts'
        : null;
    if (key != null) {
      if (!input.containsKey('messages') || input.containsKey(key)) {
        throw StateError('invalid');
      }
      input[key] = input.remove('messages');
    }
    return (native, input);
  }

  final bool _enableStructuralWrites;
  final FutureOr<bool> Function(
    ChatCardStructuralRequestProposal proposal, {
    required bool Function() isCurrent,
    required Future<void> revoked,
  })?
  confirmStructural;
  final Future<Map<String, Object?>> Function(String scope)?
  readScopedVariables;
  final Future<int?> Function(
    String scope,
    Map<String, Object?> values, {
    required String opId,
    required int expectedRevision,
    required bool Function() isCurrent,
    required Future<void> revoked,
  })?
  writeScopedVariables;
  ChatCardMessageVariableWriter? get writeMessageVariables =>
      _injectedWriteMessageVariables ?? _writeMessageVariables;

  Future<int?> _writeMessageVariables(
    String sessionId,
    String messageId,
    int swipeId, {
    required int expectedRevision,
    required String opId,
    required Map<String, Object?> values,
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) {
    final session = _session;
    if (session == null || session.id != sessionId) return Future.value(null);
    final stream = session.messageStream;
    final index = stream.indexOfId(messageId);
    final source = index < 0 ? null : stream.messageAt(index);
    if (source == null || swipeId < 0 || swipeId >= source.variables.length) {
      return Future.value(null);
    }
    final candidateId = source.candidateIdAt(swipeId);
    if (candidateId == null) return Future.value(null);
    final safe = VariableValues(values).entries;
    final digest = sha256
        .convert(
          utf8.encode(
            jsonEncode(
              _canonical({
                'method': 'vars.message.replace',
                'expectedRevision': expectedRevision,
                'source': [sessionId, messageId, candidateId],
                'variables': safe,
              }),
            ),
          ),
        )
        .toString();
    final key = ('vars-message:$messageId:$candidateId', opId);
    final receipt = _receipts[key];
    if (receipt != null) {
      return Future.value(
        receipt.digest == digest &&
                receipt.revision == expectedRevision + 1
            ? receipt.revision
            : null,
      );
    }
    if (_receipts.length >= 256) return Future.value(null);
    return _serializeWrite<int?>(
      session,
      (current) async {
        if (!current() || session.revision != expectedRevision) return null;
        final latestStream = session.messageStream;
        final latestIndex = latestStream.indexOfId(messageId);
        final latest = latestIndex < 0
            ? null
            : latestStream.messageAt(latestIndex);
        final latestSwipe = latest?.candidateIds.indexOf(candidateId) ?? -1;
        if (latest == null ||
            latestSwipe < 0 ||
            latestSwipe >= latest.variables.length ||
            latest.candidateIdAt(latestSwipe) != candidateId) {
          return null;
        }
        final variables = List<Map<String, Object?>>.of(latest.variables);
        variables[latestSwipe] = safe;
        final updated = ChatMessageRecord(
          id: latest.id,
          role: latest.role,
          name: latest.name,
          hidden: latest.hidden,
          mes: latest.mes,
          createdAt: latest.createdAt,
          swipes: latest.swipes,
          candidateIds: latest.candidateIds,
          swipeId: latest.swipeId,
          variables: variables,
          swipeInfo: latest.swipeInfo,
          extra: latest.extra,
        );
        final next = latestStream.copyWith(
          messages: [
            for (final item in latestStream.messages)
              item.id == latest.id ? updated : item,
          ],
        );
        bool beforeCommitCurrent() =>
            current() &&
            session.revision == expectedRevision &&
            session.messageStream.indexOfId(messageId) == latestIndex &&
            session.messageStream.messageAt(latestIndex)?.candidateIdAt(
                  latestSwipe,
                ) ==
                candidateId;
        _writing = true;
        try {
          final revision = await chat.commitCardScriptStream(
            next,
            updates: [updated],
            expectedRevision: expectedRevision,
            isCurrent: beforeCommitCurrent,
          );
          if (session.revision != revision ||
              session.savedRevision != revision ||
              session.saveFailed) {
            return null;
          }
          _receipts[key] = (digest: digest, revision: revision);
          return revision;
        } on StateError {
          return null;
        } on Object {
          return null;
        } finally {
          _writing = false;
        }
      },
      isCurrent: isCurrent,
      revoked: revoked,
    );
  }

  final _requests = <_CardScriptRequestLease>{};
  final _receipts = <(String, String), ({String digest, int revision})>{};
  bool _writing = false;
  bool _revoked = false;

  /// Script-owned variable tables persisted with the chat: `preset` and the
  /// per-id `script:<id>` / `extension:<id>` entries. They live beside the
  /// persisted chat table in opaque chat metadata, so they survive reloads and
  /// share the same revision CAS as every other card script write.
  Map<String, Object?> get _scriptVariables {
    final raw = _session?.messageStream.chatMetadata['scriptVariables'];
    if (raw is! Map<String, Object?>) return const {};
    return {
      for (final entry in raw.entries)
        if (entry.value is Map<String, Object?>)
          entry.key: Map<String, Object?>.of(
            entry.value as Map<String, Object?>,
          ),
    };
  }

  /// 当前会话按脚本保存的按钮表：`{scriptId: [{name, visible}]}`。
  /// 与 `scriptVariables` 同层存放于会话不透明元数据，缺失时即空表。
  Map<String, Object?> get _scriptButtons {
    final raw = _session?.messageStream.chatMetadata['scriptButtons'];
    if (raw is! Map<String, Object?>) return const {};
    final result = <String, Object?>{};
    for (final entry in raw.entries) {
      final buttons = entry.value;
      if (buttons is! List) continue;
      final parsed = <Object?>[];
      var valid = true;
      for (final button in buttons) {
        if (button is! Map) {
          valid = false;
          break;
        }
        final name = button['name'];
        final visible = button['visible'];
        if (name is! String || name.isEmpty || name.length > 128) {
          valid = false;
          break;
        }
        parsed.add(Map<String, Object?>.unmodifiable({
          'name': name,
          'visible': visible is bool ? visible : true,
        }));
      }
      if (valid) result[entry.key] = List<Object?>.unmodifiable(parsed);
    }
    return result;
  }

  /// 供可信 UI 投影的可见按钮事件：只读取当前会话与仍在授权中的宿主。
  List<({String id, String label})> get visibleScriptButtons {
    if (!_current()) return const [];
    final result = <({String id, String label})>[];
    for (final entry in _scriptButtons.entries) {
      final scriptId = entry.key;
      final buttons = entry.value;
      if (buttons is! List) continue;
      for (final button in buttons) {
        if (button is! Map || button['visible'] != true) continue;
        final name = button['name'];
        if (name is! String || name.isEmpty) continue;
        result.add((id: _buttonEvent(scriptId, name), label: name));
      }
    }
    return List.unmodifiable(result);
  }

  /// 按钮事件名与桥内实现一致：`${script_id}_${cyrb53(name)}`。
  static String _buttonEvent(String scriptId, String name) =>
      '${scriptId}_${_cyrb53(name)}';

  /// 与 JSR `getStringHash` 相同的 cyrb53，仅使用 32 位无符号运算。
  static int _cyrb53(String text, [int seed = 0]) {
    const mask = 0xffffffff;
    int imul(int a, int b) => (a * b) & mask;
    var h1 = 0xdeadbeef ^ seed;
    var h2 = 0x41c6ce57 ^ seed;
    for (final unit in text.codeUnits) {
      h1 = imul(h1 ^ unit, 2654435761);
      h2 = imul(h2 ^ unit, 1597334677);
    }
    h1 = imul(h1 ^ (h1 >> 16), 2246822507) ^ imul(h2 ^ (h2 >> 13), 3266489909);
    h2 = imul(h2 ^ (h2 >> 16), 2246822507) ^ imul(h1 ^ (h1 >> 13), 3266489909);
    return 4294967296 * (2097151 & h2) + (h1 & mask);
  }

  /// UI 触发已保存按钮的事件；事件名必须属于当前会话保存的按钮，不能由调用方拼接。
  Future<void> triggerScriptButton(String event) async {
    _check();
    if (!_isSavedButtonEvent(event)) throw StateError('unavailable');
    await dispatchHostEvent(event, const []);
  }

  bool _isSavedButtonEvent(String event) {
    for (final entry in _scriptButtons.entries) {
      final scriptId = entry.key;
      final buttons = entry.value;
      if (buttons is! List) continue;
      for (final button in buttons) {
        if (button is! Map) continue;
        final name = button['name'];
        if (name is String && _buttonEvent(scriptId, name) == event) return true;
      }
    }
    return false;
  }

  /// 本轮生成可消费的注入项；只在宿主仍授权且会话未切换时返回。
  List<NyxPromptInjection> get promptInjections {
    if (!_current()) return const [];
    return List.unmodifiable(_injectedPrompts.values);
  }

  /// 生成成功后移除一次性注入；常驻注入保留到脚本撤回或宿主撤销。
  void consumePromptInjections(List<NyxPromptInjection> used) {
    if (used.isEmpty) return;
    final consumed = Set<NyxPromptInjection>.identity()
      ..addAll(used.where((item) => item.ephemeral));
    _injectedPrompts.removeWhere((_, item) => consumed.contains(item));
  }

  final _injectedPrompts = <String, NyxPromptInjection>{};

  static String _scriptScopeKey(String type, Map<String, Object?> target) {
    if (type == 'preset') {
      _keys(target, const {'type'});
      return 'preset';
    }
    final idKey = '${type}_id';
    _keys(target, {'type', idKey});
    final id = target[idKey];
    if (id is! String || id.isEmpty || id.length > 256) {
      throw StateError('invalid');
    }
    return '$type:$id';
  }

  Future<int> _writeScriptScope(
    String key,
    Map<String, Object?> values, {
    required String opId,
    required int expectedRevision,
    required int sourceIndex,
    required String sourceId,
    required String candidateId,
    required int sourceSwipeId,
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) {
    final session = _session!;
    final safe = VariableValues(values).entries;
    bool sourceCurrent() {
      final latest = session.messageStream.messageAt(sourceIndex);
      return latest != null &&
          latest.id == sourceId &&
          latest.swipeId == sourceSwipeId &&
          latest.candidateIdAt(sourceSwipeId) == candidateId;
    }
    final digest = sha256
        .convert(
          utf8.encode(
            jsonEncode(
              _canonical({
                'method': 'vars.scope.replace',
                'expectedRevision': expectedRevision,
                'scope': key,
                'source': [sourceId, candidateId],
                'variables': safe,
              }),
            ),
          ),
        )
        .toString();
    final receiptKey = ('vars-scope:$key', opId);
    final receipt = _receipts[receiptKey];
    if (receipt != null) {
      if (receipt.digest != digest ||
          receipt.revision != expectedRevision + 1) {
        throw StateError('stale');
      }
      return Future.value(receipt.revision);
    }
    if (_receipts.length >= 256) throw StateError('limit');
    return _serializeWrite<int>(
      session,
      (current) async {
        if (!current() ||
            session.revision != expectedRevision ||
            !sourceCurrent()) {
          throw StateError('stale');
        }
        _writing = true;
        try {
          final revision = await chat.commitCardScriptStream(
            session.messageStream,
            scopedVariables: {..._scriptVariables, key: safe},
            expectedRevision: expectedRevision,
            isCurrent: () =>
                current() &&
                session.revision == expectedRevision &&
                sourceCurrent(),
          );
          if (session.revision != revision ||
              session.savedRevision != revision ||
              session.saveFailed) {
            throw StateError('save_failed');
          }
          _receipts[receiptKey] = (digest: digest, revision: revision);
          return revision;
        } finally {
          _writing = false;
        }
      },
      isCurrent: isCurrent,
      revoked: revoked,
    );
  }

  static final _declaredScriptId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$');

  /// 声明的脚本标识必须与文档楼层一致；卡片自身的 `nyx-card-<index>` 由宿主签发，
  /// 脚本不能借声明改写其他楼层。子帧标识由已认证文档内的父桥分配，按格式与文档作用域校验。
  static String _verifiedScriptId(String declared, int messageIndex) {
    if (declared.startsWith('nyx-card-')) {
      if (declared != 'nyx-card-$messageIndex') throw StateError('unavailable');
      return declared;
    }
    if (!_declaredScriptId.hasMatch(declared) ||
        const {'__proto__', 'constructor', 'prototype'}.contains(declared)) {
      throw StateError('invalid');
    }
    return declared;
  }

  /// 保存当前脚本的按钮表；只替换该脚本条目，其他脚本保持不变。
  Future<Object?> _replaceScriptButtons(
    Map<String, Object?> params, {
    required int messageIndex,
    required bool Function() requestCurrent,
    required Future<void> revoked,
  }) async {
    _keys(params, const {'script_id', 'buttons'});
    final declared = params['script_id'];
    final raw = params['buttons'];
    if (declared is! String || raw is! List || raw.length > 64) {
      throw StateError('invalid');
    }
    final scriptId = _verifiedScriptId(declared, messageIndex);
    final buttons = <Object?>[];
    for (final item in raw) {
      if (item is! Map<String, Object?>) throw StateError('invalid');
      _keys(item, const {'name', 'visible'});
      final name = item['name'];
      final visible = item.containsKey('visible') ? item['visible'] : true;
      if (name is! String ||
          name.isEmpty ||
          name.length > 128 ||
          visible is! bool) {
        throw StateError('invalid');
      }
      buttons.add(
        Map<String, Object?>.unmodifiable({'name': name, 'visible': visible}),
      );
    }
    final session = _session!;
    final current = _scriptButtons;
    final next = Map<String, Object?>.of(current);
    if (buttons.isEmpty) {
      // 单脚本清空只移除自己的条目；整份清空仍由空表请求完成。
      if (!current.containsKey(scriptId)) return {'revision': session.revision};
      next.remove(scriptId);
    } else {
      next[scriptId] = List<Object?>.unmodifiable(buttons);
    }
    if (_sameButtonTable(current, next)) return {'revision': session.revision};
    final revision = await _serializeWrite<int>(
      session,
      (isCurrent) async {
        if (!isCurrent()) throw StateError('stale');
        final committed = await chat.commitCardScriptStream(
          session.messageStream,
          metadataPatch: {'scriptButtons': next},
          expectedRevision: session.revision,
          isCurrent: isCurrent,
        );
        if (session.revision != committed ||
            session.savedRevision != committed ||
            session.saveFailed) {
          throw StateError('stale');
        }
        return committed;
      },
      isCurrent: requestCurrent,
      revoked: revoked,
    );
    return {'revision': revision};
  }

  static bool _sameButtonTable(Map<String, Object?> a, Map<String, Object?> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key)) return false;
      if (jsonEncode(entry.value) != jsonEncode(b[entry.key])) return false;
    }
    return true;
  }

  /// 注入只登记在内存中，由宿主生成管线在请求组装时读取。
  Object? _applyPromptInjection(
    Map<String, Object?> params,
    bool Function() requestCurrent,
  ) {
    _check(requestCurrent);
    final action = params['action'];
    if (action == 'inject') {
      _keys(params, const {'action', 'once', 'prompts'});
      final once = params['once'] ?? false;
      final prompts = params['prompts'];
      if (once is! bool ||
          prompts is! List ||
          prompts.isEmpty ||
          prompts.length > 32) {
        throw StateError('invalid');
      }
      final parsed = <String, NyxPromptInjection>{};
      var bytes = 0;
      for (final entry in prompts) {
        if (entry is! Map<String, Object?>) throw StateError('invalid');
        _keys(entry, const {'id', 'position', 'depth', 'role', 'content'});
        final id = entry['id'];
        final content = entry['content'];
        final role = entry['role'];
        final position = entry['position'];
        final depth = entry['depth'] ?? 0;
        if (id is! String ||
            content is! String ||
            role is! String ||
            depth is! int ||
            depth < 0 ||
            depth > 1024 ||
            !const {'in_chat', 'none'}.contains(position)) {
          throw StateError('invalid');
        }
        bytes += utf8.encode(content).length;
        if (bytes > 262144) throw StateError('limit');
        // `none` 表示本轮不参与组装，只保留在桥内，不进入宿主注入表。
        if (position == 'none') continue;
        try {
          parsed[id] = NyxPromptInjection(
            key: id,
            content: content,
            role: role,
            position: NyxPromptPosition.inChat,
            depth: depth,
            ephemeral: once,
          );
        } on ArgumentError {
          throw StateError('invalid');
        }
      }
      final merged = {..._injectedPrompts, ...parsed};
      if (merged.length > 128) throw StateError('limit');
      _injectedPrompts
        ..clear()
        ..addAll(merged);
      return {'injected': parsed.length};
    }
    if (action == 'uninject') {
      _keys(params, const {'action', 'ids'});
      final ids = params['ids'];
      if (ids is! List || ids.length > 256) throw StateError('invalid');
      for (final id in ids) {
        if (id is! String) throw StateError('invalid');
        _injectedPrompts.remove(id);
      }
      return {'uninjected': ids.length};
    }
    throw StateError('invalid');
  }

  final void Function()? onResourcesChanged;
  StreamSubscription<void>? _resourceChanges;
  bool Function()? _worldbookScopeCurrent;
  ChatCardWorldbookReader? _worldbookReader;
  Future<void>? _worldbookPreparation;
  bool _worldbooksInvalidated = false;
  int _worldbookUpdatesInFlight = 0;
  int _worldbookChangeCount = 0;
  final _worldbookTransactions = <String, _CardWorldbookTransaction>{};
  bool _listeningForSelection = false;

  /// 从 nyx.sqlite 预读取当前会话的卡片 localStorage 快照，供首帧同步注入。
  Future<void> prepareStorage() => _storagePreparation ??= _prepareStorage();

  Future<void> _prepareStorage() async {
    if (!_current()) return;
    final repo = storageRepository;
    final session = _session;
    if (repo == null || session == null) return;
    try {
      final loaded = await repo
          .readAll(session.id)
          .timeout(const Duration(seconds: 3));
      if (_current()) {
        _localStorage = Map<String, String>.unmodifiable(loaded);
        _storageReady = true;
        _storageNeedsReset = false;
      }
    } on Object {
      // 展示可以继续，写入必须等到权威读取成功，不能把读失败伪装为空表。
      _storageNeedsReset = true;
    }
  }

  bool _current([bool Function()? requestCurrent]) {
    final token = _token;
    final active =
        !_revoked &&
        _session != null &&
        token != null &&
        identical(chat.currentSession, _session) &&
        chat.isSettingsCurrent(token) &&
        _isCurrent() &&
        _isAuthorized();
    if (!active) dispose();
    return active && (requestCurrent?.call() ?? true);
  }

  void _check([bool Function()? requestCurrent]) {
    if (!_current(requestCurrent)) throw StateError('unavailable');
  }

  /// Preloads discovery only. A missing catalog, a failed read or a timeout
  /// cannot prevent an otherwise authorized card from loading.
  Future<void> prepareWorldbooks({Duration? timeout}) =>
      _worldbookPreparation ??= _prepareWorldbooks(timeout ?? prepareTimeout);

  Future<void> _prepareWorldbooks(Duration timeout) async {
    if (!_current()) return;
    final session = _session!;
    final repository = chat.resources;
    if (repository == null) return;
    final selection = session.resources;
    final settings = session.worldbookSettings;
    bool scopeCurrent() =>
        _current() &&
        !_worldbooksInvalidated &&
        identical(session.resources, selection) &&
        identical(session.worldbookSettings, settings);
    _worldbookScopeCurrent = scopeCurrent;
    var pending = true;
    try {
      _resourceChanges = repository.changes.listen(
        (_) {
          _worldbookChangeCount++;
          _invalidateWorldbooks();
        },
        onError: (Object _) => _invalidateWorldbooks(force: true),
        onDone: () => _invalidateWorldbooks(force: true),
      );
      chat.addListener(_checkWorldbookSelection);
      _listeningForSelection = true;
      final reader = await ChatCardWorldbookReader.load(
        repository: repository,
        selection: selection,
        isCurrent: scopeCurrent,
        requestCurrent: () => pending,
      ).timeout(timeout);
      if (scopeCurrent()) _worldbookReader = reader;
    } on Object {
      // The detached catalog is optional. Do not publish partial or late data.
    } finally {
      pending = false;
    }
  }

  void _checkWorldbookSelection() {
    if (_worldbookScopeCurrent?.call() == false) {
      _invalidateWorldbooks(force: true);
    }
  }

  void _invalidateWorldbooks({bool force = false}) {
    if (!_current() ||
        _worldbooksInvalidated ||
        (!force && _worldbookUpdatesInFlight > 0)) {
      return;
    }
    _worldbooksInvalidated = true;
    for (final transaction in _worldbookTransactions.values.toList()) {
      _closeWorldbookTransaction(transaction);
    }
    _worldbookReader = null;
    onResourcesChanged?.call();
  }

  Future<ChatCardWorldbookReader> _requireWorldbookReader(
    bool Function()? requestCurrent,
  ) async {
    if (requestCurrent == null) throw StateError('unavailable');
    _check(requestCurrent);
    final existing = _worldbookReader;
    if (existing != null &&
        !_worldbooksInvalidated &&
        _worldbookScopeCurrent?.call() == true) {
      return existing;
    }
    if (_worldbookPreparation == null && !_worldbooksInvalidated) {
      throw StateError('unavailable');
    }
    await _worldbookPreparation;
    _check(requestCurrent);
    if (_worldbooksInvalidated) throw StateError('stale');
    final reader = _worldbookReader;
    if (reader == null || _worldbookScopeCurrent?.call() != true) {
      throw StateError('unavailable');
    }
    return reader;
  }

  /// Permanently ends this activation, including catalog observation and reads.
  void dispose() {
    if (_revoked) return;
    _revoked = true;
    _nativeHostInstance?.dispose();
    _eventAdapter?.dispose();
    _eventDocuments.clear();
    // 撤销或禁用后不得继续向生成管线提供过期注入。
    _injectedPrompts.clear();
    _generationCoordinator?.close();
    for (final request in _requests) {
      request.revoke();
    }
    for (final transaction in _worldbookTransactions.values.toList()) {
      _closeWorldbookTransaction(transaction);
    }
    _worldbookReader = null;
    _worldbookScopeCurrent = null;
    unawaited(_resourceChanges?.cancel());
    _resourceChanges = null;
    if (_listeningForSelection) {
      _listeningForSelection = false;
      chat.removeListener(_checkWorldbookSelection);
    }
  }

  /// Revoke synchronously, then drain accepted persistence work before its owner
  /// retires the repository. Queued work rechecks revocation before any IO.
  Future<void> close() {
    dispose();
    return _storageWrites;
  }

  bool _hasActiveVariableScope(String scope) {
    final active = chat.readActiveVariableSnapshot(_session?.id ?? '');
    final session = _session;
    if (active == null || session == null) return false;
    return switch (scope) {
      'character' => active.values.containsKey(
        VariableAddress.character(session.character.id),
      ),
      _ => false,
    };
  }

  Map<String, Object?> _worldbookSnapshot() {
    final reader = _worldbookReader;
    if (reader == null || _worldbookScopeCurrent?.call() != true) {
      return const {
        'status': 'unavailable',
        'names': null,
        'character': null,
        'chat': {'status': 'unavailable', 'name': null},
      };
    }
    Map<String, Object?> chatBinding;
    try {
      chatBinding = {
        'status': 'ready',
        'name': reader.getChatWorldbookName('current'),
      };
    } on TavernFailure {
      chatBinding = const {'status': 'unavailable', 'name': null};
    }
    return {
      'status': 'ready',
      'names': reader.getWorldbookNames(),
      'character': reader.getCharWorldbookNames('current'),
      'chat': chatBinding,
    };
  }

  Future<Object?> _getWorldbook(
    Map<String, Object?> params,
    bool Function() requestCurrent,
  ) async {
    final paged = params.containsKey('offset');
    _keys(
      params,
      paged
          ? (params.containsKey('revision')
                ? const {'name', 'offset', 'revision'}
                : const {'name', 'offset'})
          : const {'name'},
    );
    final name = params['name'];
    final offset = params['offset'];
    final revision = params['revision'];
    if (name is! String ||
        !ChatCardWorldbookReader.isValidName(name) ||
        (paged &&
            (offset is! int ||
                offset < 0 ||
                offset > ChatCardWorldbookReader.maxBookEntries)) ||
        (params.containsKey('revision') &&
            (revision is! String || revision.length > 128))) {
      throw StateError('invalid');
    }
    final reader = await _requireWorldbookReader(requestCurrent);
    try {
      final Object entries = paged
          ? await reader.getWorldbookPage(
              name,
              offset: offset as int,
              revision: revision as String?,
              requestCurrent: requestCurrent,
            )
          : await reader.getWorldbook(name, requestCurrent: requestCurrent);
      // Catalog notifications use an asynchronous broadcast stream. Allow a
      // notification already queued by a writer to invalidate this result.
      await Future<void>(() {});
      _check(requestCurrent);
      if (_worldbookScopeCurrent?.call() != true) throw StateError('stale');
      return entries;
    } on TavernFailure catch (failure) {
      throw StateError(failure.code.name);
    }
  }

  Future<Object?> _stageWorldbook(
    Map<String, Object?> params, {
    required String documentId,
    required int messageIndex,
    required ChatMessageRecord source,
    required CompatibilityScriptLease? nativeLease,
    required bool Function() requestCurrent,
    required Future<void> revoked,
  }) async {
    if (params['v'] != 1) TavernProtocol.fail(TavernError.invalid);
    final stage = params['stage'];
    final document = nativeLease == null
        ? null
        : chatCardEventDocumentIdentity(nativeLease.identity);
    if (stage == 'begin') {
      TavernProtocol.keys(params, const {
        'v',
        'stage',
        'name',
        'revision',
        'total',
      });
      final name = params['name'];
      final revision = params['revision'];
      final total = params['total'];
      if (name is! String ||
          !ChatCardWorldbookReader.isValidName(name) ||
          revision is! String ||
          revision.isEmpty ||
          revision.length > 128 ||
          total is! int ||
          total < 0) {
        TavernProtocol.fail(TavernError.invalid);
      }
      if (total > ChatCardWorldbookPatch.maxSparseEntries) {
        TavernProtocol.fail(TavernError.limit);
      }
      final reader = await _requireWorldbookReader(requestCurrent);
      final baseline = reader.bookAtRevision(name, revision);
      final catalogRevision = reader.catalogRevision;
      if (baseline.entries.length > ChatCardWorldbookPatch.maxSparseEntries) {
        TavernProtocol.fail(TavernError.limit);
      }
      if (_worldbookTransactions.length >= 4 ||
          _worldbookTransactions.values.any(
            (item) => item.documentId == documentId,
          )) {
        throw StateError('busy');
      }
      final transaction = _CardWorldbookTransaction(
        id: newOpaqueId(),
        documentId: documentId,
        document: document,
        messageIndex: messageIndex,
        name: name,
        revision: revision,
        total: total,
        scopeCurrent: () =>
            _worldbookScopeCurrent?.call() == true &&
            identical(_worldbookReader, reader) &&
            reader.catalogRevision == catalogRevision &&
            _sourceMatches(messageIndex, source),
      );
      _worldbookTransactions[transaction.id] = transaction;
      void checkSource() {
        if (!transaction.isCurrent()) _closeWorldbookTransaction(transaction);
      }

      chat.addListener(checkSource);
      transaction.stopWatching = () => chat.removeListener(checkSource);
      transaction.timer = Timer(
        _CardWorldbookTransaction.lifetime,
        () => _closeWorldbookTransaction(transaction),
      );
      _watchWorldbookRequest(transaction, nativeLease);
      return {'transaction': transaction.id};
    }
    if (stage != 'append' && stage != 'commit' && stage != 'abort') {
      TavernProtocol.fail(TavernError.invalid);
    }
    TavernProtocol.keys(
      params,
      stage == 'append'
          ? const {'v', 'stage', 'transaction', 'offset', 'patches'}
          : const {'v', 'stage', 'transaction'},
    );
    final id = params['transaction'];
    if (id is! String || id.isEmpty || id.length > 128) {
      TavernProtocol.fail(TavernError.invalid);
    }
    final transaction = _worldbookTransactions[id];
    if (transaction == null) {
      if (stage == 'abort') return {'aborted': false};
      TavernProtocol.fail(TavernError.stale);
    }
    if (transaction.documentId != documentId ||
        transaction.document != document ||
        transaction.messageIndex != messageIndex) {
      TavernProtocol.fail(TavernError.denied);
    }
    if (!transaction.isCurrent()) {
      _closeWorldbookTransaction(transaction);
      TavernProtocol.fail(TavernError.stale);
    }
    _watchWorldbookRequest(transaction, nativeLease);
    if (stage == 'abort') {
      _closeWorldbookTransaction(transaction);
      return {'aborted': true};
    }
    if (transaction.committing) TavernProtocol.fail(TavernError.stale);
    try {
      if (stage == 'append') {
        final offset = params['offset'];
        final patches = params['patches'];
        if (offset is! int || patches is! List<Object?>) {
          TavernProtocol.fail(TavernError.invalid);
        }
        transaction.append(offset, patches);
        return {'nextOffset': transaction.patches.length};
      }
      if (transaction.patches.length != transaction.total) {
        TavernProtocol.fail(TavernError.invalid);
      }
      transaction.committing = true;
      // Pass a snapshot: a timer or source revoke may clear the staging buffer.
      return await _replaceWorldbook(
        {'name': transaction.name, 'entries': List.of(transaction.patches)},
        () => transaction.isCurrent() && requestCurrent(),
        Future.any<void>([revoked, transaction.closed.future]),
        expectedRevision: transaction.revision,
      );
    } catch (_) {
      _closeWorldbookTransaction(transaction);
      rethrow;
    } finally {
      if (stage == 'commit') _closeWorldbookTransaction(transaction);
    }
  }

  void _watchWorldbookRequest(
    _CardWorldbookTransaction transaction,
    CompatibilityScriptLease? lease,
  ) {
    if (lease == null) return;
    // A successful transport call ends normally; it does not revoke its draft.
    unawaited(
      lease.ended.then<void>((reason) {
        if (reason != null) _closeWorldbookTransaction(transaction);
      }),
    );
  }

  void _closeWorldbookTransaction(_CardWorldbookTransaction transaction) {
    if (!identical(_worldbookTransactions[transaction.id], transaction)) return;
    _worldbookTransactions.remove(transaction.id);
    transaction.close();
  }

  Future<Object?> _replaceWorldbook(
    Map<String, Object?> params,
    bool Function() requestCurrent,
    Future<void> revoked, {
    String? expectedRevision,
  }) async {
    TavernProtocol.keys(params, const {'name', 'entries'});
    final confirm = confirmWorldbookReplace;
    final token = _token;
    final session = _session;
    final repository = chat.resources;
    if (confirm == null ||
        token == null ||
        session == null ||
        repository == null) {
      throw StateError('unavailable');
    }
    final name = params['name'];
    final rawEntries = params['entries'];
    if (name is! String ||
        !ChatCardWorldbookReader.isValidName(name) ||
        rawEntries is! List) {
      throw StateError('invalid');
    }
    try {
      final reader = await _requireWorldbookReader(requestCurrent);
      final book = reader.bookAtRevision(
        name,
        expectedRevision ?? reader.revisionForName(name),
      );
      final catalogRevision = reader.catalogRevision;
      bool current() =>
          requestCurrent() &&
          _worldbookScopeCurrent?.call() == true &&
          identical(_worldbookReader, reader) &&
          reader.catalogRevision == catalogRevision;
      final patch = ChatCardWorldbookPatch(
        repository: repository,
        currentContextIdentity: () => _token,
        currentSelection: () => session.resources,
        isCurrent: () => _current(),
        publishGuarded: ({
          required expectedCatalogRevision,
          required checkCurrent,
          required update,
        }) {
          if (expectedCatalogRevision != catalogRevision) {
            throw const ResourceCatalogException(ResourceCatalogIssue.conflict);
          }
          checkCurrent();
          return update();
        },
      );
      final edit = await patch.prepareSparse(
        contextIdentity: token,
        selection: session.resources,
        baseline: book,
        expectedCatalogRevision: catalogRevision,
        patches: rawEntries,
        requestCurrent: current,
        allowAppend: expectedRevision != null,
      );
      if (!edit.hasChanges) return {'updated': false};
      final confirmed = await confirm(
        edit,
        isCurrent: current,
        revoked: revoked,
      );
      final approval = patch.approve(edit, confirmedSharedMutation: confirmed);
      final observedChanges = _worldbookChangeCount;
      var published = false;
      _worldbookUpdatesInFlight++;
      try {
        final result = await patch.commit(edit, approval: approval);
        published = true;
        final saved = result.worldbooks
            .where((item) => item.id == book.id)
            .single;
        var readerUpdated = false;
        final mayNotify = current();
        if (_worldbookScopeCurrent?.call() == true &&
            identical(_worldbookReader, reader)) {
          reader.replaceCachedBook(
            name,
            saved,
            catalogRevision: result.revision,
          );
          readerUpdated = true;
          for (final pending in _worldbookTransactions.values.toList()) {
            if (!pending.isCurrent()) _closeWorldbookTransaction(pending);
          }
        }
        // Notify listeners only after durable publication and reader replacement.
        // They can reload the committed book through the scoped read API.
        if (mayNotify &&
            readerUpdated &&
            _current() &&
            _worldbookScopeCurrent?.call() == true &&
            identical(_worldbookReader, reader)) {
          final exported = TavernResourceDtoMapper.worldbookEntries(saved);
          final entries = <String, Object?>{};
          for (final (index, entry) in saved.entries.indexed) {
            final uid = exported[index]['uid'];
            if (uid is int) {
              entries['$uid'] = projectStWorldInfoEntry(
                entry,
                uid: uid,
                displayIndex: index,
              );
            }
          }
          unawaited(
            dispatchHostEvent('worldinfo_updated', [
              name,
              {'entries': entries},
            ]).then<void>((_) {}, onError: (Object _) {}),
          );
        }
        // A stale transport may drop this ACK; the resource is already committed.
        return {'updated': true};
      } finally {
        await Future<void>(() {});
        _worldbookUpdatesInFlight--;
        // Suppress at most our own catalog notice, not a second writer's.
        if (_worldbookChangeCount - observedChanges > (published ? 1 : 0)) {
          _invalidateWorldbooks(force: true);
        }
      }
    } on TavernFailure catch (failure) {
      throw StateError(failure.code.name);
    } on ResourceCatalogException catch (failure) {
      throw StateError(switch (failure.issue) {
        ResourceCatalogIssue.conflict => 'conflict',
        ResourceCatalogIssue.tooLarge => 'limit',
        ResourceCatalogIssue.invalid => 'invalid',
        _ => 'unavailable',
      });
    } on StateError {
      rethrow;
    } on Object {
      throw StateError('unavailable');
    }
  }

  /// The explicit allowlist excludes provider settings, credentials, global
  /// variables and plugin grants. Message indices are the canonical stream's
  /// array indices, including unprojected and hidden records.
  Map<String, Object?> snapshot() {
    _check();
    final session = _session!;
    final stream = session.messageStream;
    final active = chat.readActiveVariableSnapshot(session.id);
    final characterAddress = VariableAddress.character(session.character.id);
    final character = active?.values[characterAddress]?.entries;
    return {
      'revision': session.revision,
      'messages': [
        for (final record in stream.messages)
          {
            'name': record.name,
            'role': record.role.value,
            'is_hidden': record.hidden,
            'swipe_id': record.swipeId,
            'swipes': record.swipes,
            'swipes_data': record.variables,
            'swipes_info': record.swipeInfo,
          },
      ],
      // Use the persisted table, not a derived MVU projection that would be
      // replayed twice when a script replaces the chat table.
      'variables': {
        'chat': stream.chatVariables,
        'character': ?character,
        ..._scriptVariables,
      },
      'localStorage': Map<String, String>.of(_localStorage),
      'localStorageState': {
        'epoch': _storageEpoch,
        'revision': _storageRevision,
        'ready': _storageReady,
        'needsReset': _storageNeedsReset,
      },
      'context': {
        'chatId': session.id,
        'characterId': session.character.id,
        'userName': session.macros.userName,
        'characterName': session.character.name,
        'characterData': TavernResourceDtoMapper.character(session.character),
        'worldbooks': _worldbookSnapshot(),
        // 文档重建后桥用该表恢复各脚本的按钮，缺失时为空。
        'script_buttons': _scriptButtons,
      },
    };
  }

  /// Adds the native request deadline and cancellation signal. Only this
  /// entry point can reach the optional structural owner or generation
  /// coordinator, and neither is inferred from script data.
  Future<Object?> dispatchTrusted(
    String method,
    Map<String, Object?> params, {
    required ChatCardScriptRequestContext request,
  }) {
    final call = _nativeCall(method, params);
    return dispatchNativeTrusted(call.$1, call.$2, request: request);
  }

  Future<Object?> _dispatchWithLease(
    String method,
    Map<String, Object?> params, {
    required ChatCardScriptRequestContext request,
  }) async {
    _check();
    if (_requests.length >= 16) throw StateError('busy');
    _validateDocument(request.documentId);
    final session = _session!;
    final nativeIdentity = request._nativeLease?.identity;
    if (nativeIdentity != null) {
      if (nativeIdentity.sessionId != session.id) throw StateError('stale');
      final document = chatCardEventDocumentIdentity(nativeIdentity);
      for (final transaction in _worldbookTransactions.values.toList()) {
        if (transaction.document?.frameId == document.frameId &&
            transaction.document != document) {
          _closeWorldbookTransaction(transaction);
        }
      }
    }
    final source = session.messageStream.messageAt(request.messageIndex);
    if (source == null) throw StateError('stale');
    final mutatesSource = const {
      'chat.create',
      'chat.delete',
      'chat.rotate',
      'chat.set',
    }.contains(method);
    final lease = _CardScriptRequestLease(
      request,
      () =>
          _current() &&
          (mutatesSource || _sourceMatches(request.messageIndex, source)),
    );
    _requests.add(lease);
    void checkActivation() => lease.isCurrent();
    chat.addListener(checkActivation);
    try {
      // Give an already completed revocation future a chance to close the
      // lease before calling any owner.
      await Future<void>.value();
      _check(lease.isCurrent);
      bool sourceCurrent() =>
          lease.isCurrent() && _sourceMatches(request.messageIndex, source);
      final scoped = ChatCardScriptRequestContext._(
        messageIndex: request.messageIndex,
        documentId: request.documentId,
        isCurrent: sourceCurrent,
        deadline: request.deadline,
        revoked: lease.revoked,
        nativeLease: request._nativeLease,
      );
      late final Future<Object?> work;
      switch (method) {
        case 'chat.create':
        case 'chat.delete':
        case 'chat.rotate':
          if (!_enableStructuralWrites) throw StateError('unavailable');
          _check(sourceCurrent);
          work = _write(
            method,
            params,
            request.messageIndex,
            request.documentId,
            lease.isCurrent,
            structuralRequest: scoped,
          );
        case 'event.subscribe':
        case 'event.unsubscribe':
        case 'event.emit':
        case 'event.emitAndWait':
        case 'event.ack':
          _check(sourceCurrent);
          work = _dispatchEvent(method, _safe(params), request._nativeLease);
        case 'generate.start':
        case 'generate.raw':
        case 'generate.cancel':
          final coordinator = _generationCoordinator;
          if (coordinator == null) throw StateError('unavailable');
          _check(sourceCurrent);
          work = _generate(method, params, coordinator, scoped);
        default:
          _check(sourceCurrent);
          work = _dispatchOperation(
            method,
            params,
            messageIndex: request.messageIndex,
            documentId: request.documentId,
            requestCurrent:
                method == 'chat.set' ||
                    method == 'vars.set' ||
                    method == 'vars.get' ||
                    method == 'vars.replace'
                ? lease.isCurrent
                : sourceCurrent,
            requestRevoked: scoped.revoked,
            nativeLease: scoped.nativeLease,
          );
      }
      // Keep the real work Future attached to the native budget. The native
      // registry settles the RPC on cancellation without releasing work slots
      // occupied by uncancellable approval or persistence awaits.
      final result = await work;
      // The structural owner may move/remove the source in its own commit.
      // Only the document and activation must still be current for its ACK.
      _check(lease.isCurrent);
      return result;
    } finally {
      lease.finish();
      _requests.remove(lease);
      chat.removeListener(checkActivation);
    }
  }

  Future<Object?> _dispatchEvent(
    String method,
    Map<String, Object?> params,
    CompatibilityScriptLease? lease,
  ) async {
    final adapter = _eventAdapter;
    if (adapter == null || lease == null || !lease.isCurrent()) {
      throw StateError('unavailable');
    }
    final identity = chatCardEventDocumentIdentity(lease.identity);
    final session = _session;
    final token = _token;
    if (session == null ||
        token == null ||
        identity.sessionId != session.id ||
        identity.epoch != adapter.epoch) {
      throw StateError('unavailable');
    }
    _attachEventDocument(adapter, identity);
    try {
      return await adapter.dispatch(
        method,
        params,
        identity: lease.identity,
        lease: lease,
      );
    } on ChatCardEventException catch (failure) {
      throw StateError(switch (failure.code) {
        ChatCardEventError.invalidArgument => 'invalid',
        ChatCardEventError.limitExceeded => 'limit',
        _ => 'unavailable',
      });
    }
  }

  void _attachEventDocument(
    ChatCardEventAdapter adapter,
    ChatCardEventDocumentIdentity identity,
  ) {
    final prior = _eventDocuments[identity.frameId];
    if (prior != null && prior != identity) {
      adapter.revokeDocument(prior);
      _eventDocuments.remove(identity.frameId);
    }
    bool current() =>
        _current() &&
        _session?.id == identity.sessionId &&
        adapter.epoch == identity.epoch &&
        _eventDocuments[identity.frameId] == identity;
    if (prior == identity) {
      if (!current()) {
        adapter.revokeDocument(identity);
        _eventDocuments.remove(identity.frameId);
        throw StateError('unavailable');
      }
      return;
    }
    _eventDocuments[identity.frameId] = identity;
    try {
      adapter.attachDocument(identity, isCurrent: current);
    } on Object {
      _eventDocuments.remove(identity.frameId);
      rethrow;
    }
  }

  /// Trusted host lifecycle dispatch. Only application code may call this;
  /// script requests can only emit custom document-local events above.
  Future<ChatCardEventReport> dispatchHostEvent(
    String event,
    List<Object?> args, {
    ChatCardEventDocumentIdentity? target,
    bool Function()? requestCurrent,
  }) {
    final adapter = _eventAdapter;
    if (adapter == null) throw StateError('unavailable');
    if (target != null) _attachEventDocument(adapter, target);
    return adapter.dispatchHost(
      event,
      args,
      target: target,
      requestCurrent: requestCurrent,
    );
  }

  /// Trusted ACK entry for the platform script-event callback. The document
  /// identity must be copied from the original native delivery, never from
  /// script JSON.
  bool acknowledgeScriptEvent(
    ChatCardEventDocumentIdentity document, {
    required String eventId,
    required bool ok,
  }) {
    final adapter = _eventAdapter;
    if (adapter == null || !_current()) return false;
    return adapter.acknowledge(document, eventId: eventId, ok: ok);
  }

  void revokeEventDocument(ChatCardEventDocumentIdentity identity) {
    for (final transaction in _worldbookTransactions.values.toList()) {
      if (transaction.document == identity) {
        _closeWorldbookTransaction(transaction);
      }
    }
    _eventAdapter?.revokeDocument(identity);
    if (_eventDocuments[identity.frameId] == identity) {
      _eventDocuments.remove(identity.frameId);
    }
  }

  Future<Object?> _generate(
    String method,
    Map<String, Object?> input,
    ChatCardGenerationHost coordinator,
    ChatCardScriptRequestContext request,
  ) async {
    final params = _safe(input);
    final native = request._nativeLease;
    if (native == null) throw StateError('unavailable');
    _check(request.isCurrent);
    final Object result;
    // The coordinator already observes native cancellation per job. If only
    // this host's additional source/activation guard ended, fail closed for
    // the coordinator activation as well.
    void Function()? cancel = () {
      if (native.isCurrent()) coordinator.close();
    };
    unawaited(request.revoked.then<void>((_) => cancel?.call()));
    try {
      result = await coordinator.dispatch(method, params, lease: native);
    } on ChatCardGenerationHostFailure catch (failure) {
      throw StateError(failure.code.name);
    } finally {
      cancel = null;
    }
    _check(request.isCurrent);
    return result;
  }

  bool _sourceMatches(int index, ChatMessageRecord source) {
    final current = _session!.messageStream.messageAt(index);
    return current?.id == source.id && current?.swipeId == source.swipeId;
  }

  static void _validateDocument(String documentId) {
    if (documentId.isEmpty || documentId.length > 4096) {
      throw StateError('invalid');
    }
  }

  /// Legacy local callers retain their narrower, non-structural authority.
  Future<Object?> dispatch(
    String method,
    Map<String, Object?> params, {
    required int messageIndex,
    required String documentId,
    bool Function()? requestCurrent,
  }) => _dispatchOperation(
    method,
    params,
    messageIndex: messageIndex,
    documentId: documentId,
    requestCurrent: requestCurrent,
  );

  Future<Object?> _dispatchOperation(
    String method,
    Map<String, Object?> params, {
    required int messageIndex,
    required String documentId,
    bool Function()? requestCurrent,
    Future<void>? requestRevoked,
    CompatibilityScriptLease? nativeLease,
  }) async {
    _check(requestCurrent);
    _validateDocument(documentId);
    final source = _session!.messageStream.messageAt(messageIndex);
    if (source == null) throw StateError('stale');
    switch (method) {
      case 'state.flush':
        if (requestCurrent == null) throw StateError('unavailable');
        _keys(params, const {'revision'});
        if (params['revision'] != _session.revision) throw StateError('stale');
        final flushed = await _persistCurrent(requestCurrent);
        if (params['revision'] != flushed) throw StateError('stale');
        return {'revision': flushed};
      case 'chat.get':
        _keys(params, const {});
        return {
          'messages': [
            for (final message in _session.messageStream.messages)
              {
                'name': message.name,
                'role': message.role.value,
                'is_hidden': message.hidden,
                'swipe_id': message.swipeId,
                'swipes': message.swipes,
                'swipes_data': message.variables,
                'swipes_info': message.swipeInfo,
              },
          ],
        };
      case 'chat.set':
      case 'vars.set':
        if (requestCurrent == null) throw StateError('unavailable');
        return _write(
          method,
          params,
          messageIndex,
          documentId,
          requestCurrent,
          revoked: requestRevoked ?? Future<void>.value(),
        );
      case 'vars.get':
        if (requestCurrent == null) throw StateError('unavailable');
        return _readVariables(params, messageIndex, requestCurrent);
      case 'vars.replace':
        if (requestCurrent == null) throw StateError('unavailable');
        return _replaceVariables(
          params,
          messageIndex,
          documentId,
          requestCurrent,
          requestRevoked ?? Future<void>.value(),
        );
      case 'chat.create':
      case 'chat.delete':
      case 'chat.rotate':
        // Passing a reordered stream would silently keep the original order;
        // changing its length is rejected by commitCardScriptStream. Even an
        // apparent no-op must not advertise a structural capability we lack.
        throw StateError('unavailable');
      case 'worldbook.get':
        if (requestCurrent == null) throw StateError('unavailable');
        return _getWorldbook(_safe(params), requestCurrent);
      case 'worldbook.replace':
        if (requestCurrent == null || confirmWorldbookReplace == null) {
          throw StateError('unavailable');
        }
        final input = _safe(params);
        final revoked = requestRevoked ?? Future<void>.value();
        if (input.containsKey('v')) {
          return _stageWorldbook(
            input,
            documentId: documentId,
            messageIndex: messageIndex,
            source: source,
            nativeLease: nativeLease,
            requestCurrent: requestCurrent,
            revoked: revoked,
          );
        }
        return _replaceWorldbook(input, requestCurrent, revoked);
      case 'worldbook.entries':
        if (params.containsKey('offset')) {
          if (requestCurrent == null) throw StateError('unavailable');
          return _getLegacyWorldbookPage(_safe(params), requestCurrent);
        }
        return _readWorldbooks(method, _safe(params), requestCurrent);
      case 'worldbook.character':
      case 'worldbook.settings':
        return _readWorldbooks(method, _safe(params), requestCurrent);
      case 'character.get':
        _keys(params, const {});
        return TavernResourceDtoMapper.character(_session.character);
      case 'persona.get':
        _keys(params, const {});
        final persona = _session.persona;
        if (persona == null) throw StateError('unavailable');
        return TavernResourceDtoMapper.persona(
          persona,
          isDefault: _session.personaId == null,
        );
      case 'preset.get':
        _keys(params, const {});
        final session = _session;
        final repository = chat.resources;
        if (repository == null) throw StateError('unavailable');
        final catalog = await repository.loadForCharacter(
          characterId: session.character.id,
          presetId: session.resources.presetId,
          useDefaultPreset:
              session.resources.presetMode == ChatPresetMode.inherit,
        );
        _check(requestCurrent);
        final presetId = session.resources.presetMode == ChatPresetMode.none
            ? null
            : session.resources.presetMode == ChatPresetMode.selected
            ? session.resources.presetId
            : catalog.defaultPresetId;
        final preset = presetId == null
            ? null
            : catalog.presets.where((item) => item.id == presetId).firstOrNull;
        if (preset == null) throw StateError('unavailable');
        return TavernResourceDtoMapper.preset(preset);
      case 'session.resources':
        _keys(params, const {});
        final session = _session;
        return {
          'sessionId': session.id,
          'characterId': session.character.id,
          'presetMode': session.resources.presetMode.name,
          'presetId': session.resources.presetId,
          'characterWorldbookId': session.resources.characterWorldbookId,
          'worldbookIds': List<String>.of(session.resources.worldbookIds),
          'regexRuleIds': List<String>.of(session.resources.regexRuleIds),
          'quickPhraseIds': List<String>.of(session.resources.quickPhraseIds),
          'worldbookSettings': {
            'scanDepth': session.worldbookSettings.effective.scanDepth,
            'characterBudget': session.worldbookSettings.effective.budget,
          },
        };
      case 'worldbook.globalNames':
        _keys(params, const {});
        final token = _token;
        final repository = chat.resources;
        if (token == null ||
            repository == null ||
            !chat.isSettingsCurrent(token)) {
          throw StateError('unavailable');
        }
        _check(requestCurrent);
        final catalog = await repository.load();
        _check(requestCurrent);
        if (!chat.isSettingsCurrent(token) ||
            !identical(chat.currentSession, _session)) {
          throw StateError('stale');
        }
        return {
          'names': List<String>.unmodifiable(
            catalog.worldbooks.map((book) => book.name),
          ),
        };
      case 'worldbook.names':
        _keys(params, const {});
        final reader = await _requireWorldbookReader(requestCurrent);
        return {'names': reader.getWorldbookNames()};
      case 'worldbook.characterNames':
        _keys(params, const {'name'});
        final reader = await _requireWorldbookReader(requestCurrent);
        final character = params['name'] ?? 'current';
        if (character != 'current' && character != _session.character.name) {
          throw StateError('unavailable');
        }
        return reader.getCharWorldbookNames('current');
      case 'worldbook.chatName':
        _keys(params, const {'name'});
        final reader = await _requireWorldbookReader(requestCurrent);
        final chatName = params['name'] ?? 'current';
        if (chatName != 'current' && chatName != _session.id) {
          throw StateError('unavailable');
        }
        return {'name': reader.getChatWorldbookName('current')};
      case 'storage.set':
      case 'storage.remove':
      case 'storage.clear':
      case 'storage.reset':
        return _handleStorage(method, params, requestCurrent);
      case 'slash.trigger':
        if (requestCurrent == null || nativeLease == null) {
          throw StateError('unavailable');
        }
        _keys(params, const {'command'});
        final command = params['command'];
        if (command is! String) throw StateError('invalid');
        final executor = _slashExecutor(
          messageIndex: messageIndex,
          documentId: documentId,
          requestCurrent: requestCurrent,
          requestRevoked: requestRevoked,
          lease: nativeLease,
        );
        try {
          return await executor.execute(command, lease: nativeLease);
        } on ChatCardSlashException catch (failure) {
          throw StateError(failure.code.name);
        }
      case 'prompt.inject':
        if (requestCurrent == null) throw StateError('unavailable');
        return _applyPromptInjection(_safe(params), requestCurrent);
      case 'script.buttons.set':
        if (requestCurrent == null) throw StateError('unavailable');
        return _replaceScriptButtons(
          _safe(params),
          messageIndex: messageIndex,
          requestCurrent: requestCurrent,
          revoked: requestRevoked ?? Future<void>.value(),
        );
      case 'generate.start':
      case 'generate.raw':
      case 'generate.cancel':
        // A supplied callback is not UI approval or end-to-end cancellation.
        throw StateError('unavailable');
      default:
        throw StateError('unavailable');
    }
  }

  /// Single durable persistence entry shared by `state.flush` and `/flush`.
  Future<int> _persistCurrent(bool Function() requestCurrent) async {
    if (!await chat.flush()) throw StateError('save_failed');
    _check(requestCurrent);
    return _session!.revision;
  }

  /// Durable chat-variable replacement used by `/setvar`, `/addvar` and the
  /// `/setchavar` aliases. The guarded stream owner keeps revision CAS and
  /// publication; no receipt is minted because the grammar has no operation id.
  Future<int> _commitChatVariables(
    int expectedRevision,
    Map<String, Object?> values,
    bool Function() requestCurrent,
  ) async {
    _check(requestCurrent);
    final session = _session!;
    if (session.revision != expectedRevision) throw StateError('stale');
    final stream = session.messageStream;
    final revision = await chat.commitCardScriptStream(
      stream.copyWith(
        chatMetadata: {...stream.chatMetadata, 'variables': values},
      ),
      expectedRevision: expectedRevision,
      isCurrent: () => _current(requestCurrent),
    );
    _check(requestCurrent);
    return revision;
  }

  static const _slashSystemName = 'System';

  /// Builds the slash executor for one native request. Every callback resolves
  /// to a private owner of this activation, so the closed grammar cannot reach
  /// another session, an unconfirmed structural write or a live-stream edit.
  ChatCardSlashCommands _slashExecutor({
    required int messageIndex,
    required String documentId,
    required bool Function() requestCurrent,
    required Future<void>? requestRevoked,
    required CompatibilityScriptLease lease,
  }) {
    final session = _session!;
    final source = session.messageStream.messageAt(messageIndex);
    if (source == null) throw StateError('stale');
    final request = ChatCardScriptRequestContext._(
      messageIndex: messageIndex,
      documentId: documentId,
      isCurrent: requestCurrent,
      deadline: DateTime.now().add(lease.remainingTime),
      revoked: requestRevoked ?? lease.ended.then<void>((_) {}),
      nativeLease: lease,
    );
    String opId(String kind) => 'slash-$kind-${newOpaqueId()}';

    Future<int> commitVariables(
      int expectedRevision,
      Map<String, Object?> values,
    ) async {
      final revision = await _commitChatVariables(
        expectedRevision,
        values,
        requestCurrent,
      );
      if (revision <= expectedRevision) throw StateError('save_failed');
      return revision;
    }

    final structural = _enableStructuralWrites && confirmStructural != null;
    bool sendAndTrigger(
      CompatibilityScriptLease sourceLease,
      ChatCardSlashSendAndTrigger effect,
    ) {
      _check(requestCurrent);
      if (!sourceLease.isCurrent() ||
          session.revision != effect.expectedRevision) {
        return false;
      }
      if (_token == null) return false;
      final token = _token;
      return chat.sendCardMessageAndGenerate(
        effect.text,
        isAuthorized: () =>
            _current(requestCurrent) &&
            sourceLease.isCurrent() &&
            identical(chat.currentSession, session) &&
            chat.isSettingsCurrent(token) &&
            session.revision == effect.expectedRevision,
      );
    }

    Future<int?> append(
      int expectedRevision,
      ChatCardSlashSpeaker speaker,
      String text,
    ) async {
      if (!structural) return null;
      _check(requestCurrent);
      final system = speaker == ChatCardSlashSpeaker.system;
      return _commitStructural(
        'chat.create',
        {
          'messages': [
            <String, Object?>{
              'role': system ? 'system' : 'assistant',
              'message': text,
              if (system) ...{
                'name': _slashSystemName,
                // A stored system row is projected as narrator only through
                // its public info marker; without it it would read as a reply.
                'extra': <String, Object?>{'type': 'narrator'},
              },
            },
          ],
          'options': <String, Object?>{},
          'opId': opId('create'),
          'expectedRevision': expectedRevision,
        },
        expectedRevision,
        request,
        source,
      );
    }

    Future<int?> remove(int expectedRevision, int? index) async {
      if (!structural) return null;
      _check(requestCurrent);
      final count = session.messageStream.messages.length;
      final target = index ?? count - 1;
      if (target < 0 || target >= count) throw StateError('invalid');
      return _commitStructural(
        'chat.delete',
        {
          'message_ids': [target],
          'options': <String, Object?>{},
          'opId': opId('delete'),
          'expectedRevision': expectedRevision,
        },
        expectedRevision,
        request,
        source,
      );
    }

    bool run(ChatCardSlashGeneration kind) {
      _check(requestCurrent);
      return switch (kind) {
        ChatCardSlashGeneration.continueLast => chat.continueLast(),
        ChatCardSlashGeneration.regenerate => chat.regenerateLast(),
        // The VM stops the current turn and revokes plugin and card jobs.
        ChatCardSlashGeneration.stop => _stopGeneration(),
      };
    }

    return ChatCardSlashCommands(
      isAuthorized: () => _current(requestCurrent),
      readChatVariables: (_) {
        _check(requestCurrent);
        return (
          revision: session.revision,
          values: Map<String, Object?>.of(session.messageStream.chatVariables),
        );
      },
      writeChatVariables: (_, expectedRevision, values) =>
          commitVariables(expectedRevision, values),
      readScopedVariables: readScopedVariables == null
          ? null
          : (_, scope) async {
              _check(requestCurrent);
              if (scope != 'global') throw StateError('invalid');
              final values = await readScopedVariables!(scope);
              _check(requestCurrent);
              return Map<String, Object?>.unmodifiable(values);
            },
      // Only a writer that can validate the revision it is handed and return
      // the committed scope revision may be exposed to `/setglobalvar`.
      writeScopedVariables: writeScopedVariables == null
          ? null
          : (_, expectedRevision, scope, values) async {
              _check(requestCurrent);
              if (scope != 'global') throw StateError('invalid');
              final revision = await writeScopedVariables!(
                scope,
                values,
                opId: opId('scope'),
                expectedRevision: expectedRevision,
                isCurrent: () => _current(requestCurrent),
                revoked: request.revoked,
              );
              _check(requestCurrent);
              return revision;
            },
      flushSession: (_, expectedRevision) async {
        _check(requestCurrent);
        if (session.revision != expectedRevision) throw StateError('stale');
        return _persistCurrent(requestCurrent);
      },
      appendMessage: structural
          ? (_, expectedRevision, speaker, text) =>
                append(expectedRevision, speaker, text)
          : null,
      deleteMessage: structural
          ? (_, expectedRevision, index) => remove(expectedRevision, index)
          : null,
      generate: (_, kind) => run(kind),
      confirmEffect: (lease, effect) async =>
          _current(requestCurrent) && lease.isCurrent(),
      sendMessage: structural
          ? (lease, effect) async {
              if (!_current(requestCurrent) ||
                  !lease.isCurrent() ||
                  session.revision != effect.expectedRevision) {
                return false;
              }
              // 酒馆的独立 /send 仅追加用户消息；生成由 /trigger 发起。
              final revision = await _commitStructural(
                'chat.create',
                {
                  'messages': [
                    <String, Object?>{'role': 'user', 'message': effect.text},
                  ],
                  'opId': opId('send'),
                  'expectedRevision': effect.expectedRevision,
                },
                effect.expectedRevision,
                request,
                source,
              );
              return revision == effect.expectedRevision + 1;
            }
          : null,
      sendAndTrigger: sendAndTrigger,
      runTrigger: (lease, effect) {
        if (!_current(requestCurrent) || !lease.isCurrent()) {
          throw StateError('revoked');
        }
        final accepted = chat.triggerCardReply(effect.expectedRevision);
        if (!accepted) throw StateError('unavailable');
        return '';
      },
    );
  }

  bool _stopGeneration() {
    chat.stop();
    return true;
  }

  Future<Object?> _readVariables(
    Map<String, Object?> params,
    int sourceIndex,
    bool Function() requestCurrent,
  ) async {
    _keys(params, const {'target'});
    final target = _map(params['target']);
    final type = target['type'];
    if (type is! String) throw StateError('invalid');
    _check(requestCurrent);
    final session = _session!;
    Map<String, Object?> values;
    switch (type) {
      case 'chat':
        _keys(target, const {'type'});
        values = Map<String, Object?>.of(session.messageStream.chatVariables);
      case 'message':
        _keys(target, const {'type', 'message_id', 'swipe_id'});
        final messageId = target['message_id'];
        final swipeId = target['swipe_id'];
        if (messageId is! int || swipeId is! int) {
          throw StateError('invalid');
        }
        final record = session.messageStream.messageAt(messageId);
        if (record == null ||
            swipeId < 0 ||
            swipeId >= record.variables.length) {
          throw StateError('stale');
        }
        values = Map<String, Object?>.of(record.variables[swipeId]);
      case 'global':
        _keys(target, const {'type'});
        final reader = readScopedVariables;
        if (reader == null) throw StateError('unavailable');
        values = await reader(type);
      case 'character':
        _keys(target, const {'type'});
        final active = chat.readActiveVariableSnapshot(session.id);
        values =
            active
                ?.values[VariableAddress.character(session.character.id)]
                ?.entries ??
            (throw StateError('unavailable'));
      case 'preset' || 'script' || 'extension':
        final key = _scriptScopeKey(type, target);
        final table = _scriptVariables[key];
        if (table == null) {
          values = <String, Object?>{};
        } else if (table is Map<String, Object?>) {
          values = Map<String, Object?>.of(table);
        } else {
          throw StateError('invalid');
        }
      default:
        throw StateError('invalid');
    }
    _check(requestCurrent);
    return {'variables': _safe(values)};
  }

  Future<Object?> _replaceVariables(
    Map<String, Object?> params,
    int sourceIndex,
    String documentId,
    bool Function() requestCurrent,
    Future<void> requestRevoked,
  ) async {
    _keys(params, const {'target', 'variables', 'opId', 'expectedRevision'});
    final target = _map(params['target']);
    final type = target['type'];
    final opId = params['opId'];
    final expectedRevision = params['expectedRevision'];
    if (type is! String ||
        opId is! String ||
        opId.isEmpty ||
        opId.length > 128 ||
        expectedRevision is! int ||
        expectedRevision < 0) {
      throw StateError('invalid');
    }
    final values = _safe(_map(params['variables']));
    _check(requestCurrent);
    switch (type) {
      case 'chat':
        _keys(target, const {'type'});
        return _write(
          'vars.set',
          {
            'target': target,
            'variables': values,
            'opId': opId,
            'expectedRevision': expectedRevision,
          },
          sourceIndex,
          documentId,
          requestCurrent,
          revoked: requestRevoked,
        );
      case 'message':
        _keys(target, const {'type', 'message_id', 'swipe_id'});
        final messageId = target['message_id'];
        final swipeId = target['swipe_id'];
        if (messageId is! int || swipeId is! int) {
          throw StateError('invalid');
        }
        final writer = writeMessageVariables;
        if (writer == null) throw StateError('unavailable');
        final session = _session!;
        if (session.revision != expectedRevision) throw StateError('stale');
        final record = session.messageStream.messageAt(messageId);
        if (record == null ||
            swipeId < 0 ||
            swipeId >= record.variables.length) {
          throw StateError('stale');
        }
        final revision = await writer(
          session.id,
          record.id,
          swipeId,
          expectedRevision: expectedRevision,
          opId: opId,
          values: values,
          isCurrent: requestCurrent,
          revoked: requestRevoked,
        );
        _check(requestCurrent);
        if (revision == null) throw StateError('stale');
        return {'revision': revision};
      case 'global':
        _keys(target, const {'type'});
        final writer = writeScopedVariables;
        if (writer == null) throw StateError('unavailable');
        final revision = await writer(
          type,
          values,
          opId: opId,
          expectedRevision: expectedRevision,
          isCurrent: requestCurrent,
          revoked: requestRevoked,
        );
        _check(requestCurrent);
        if (revision == null) throw StateError('stale');
        return {'revision': revision};
      case 'character':
        _keys(target, const {'type'});
        final writer = writeScopedVariables;
        if (writer == null) throw StateError('unavailable');
        final revision = await writer(
          type,
          values,
          opId: opId,
          expectedRevision: expectedRevision,
          isCurrent: requestCurrent,
          revoked: requestRevoked,
        );
        _check(requestCurrent);
        if (revision == null) throw StateError('stale');
        return {'revision': revision};
      case 'preset' || 'script' || 'extension':
        final key = _scriptScopeKey(type, target);
        final session = _session!;
        if (session.revision != expectedRevision) throw StateError('stale');
        final source = session.messageStream.messageAt(sourceIndex);
        if (source == null) throw StateError('stale');
        final candidateId = source.candidateIdAt(source.swipeId);
        if (candidateId == null) throw StateError('stale');
        final revision = await _writeScriptScope(
          key,
          values,
          opId: opId,
          expectedRevision: expectedRevision,
          sourceIndex: sourceIndex,
          sourceId: source.id,
          candidateId: candidateId,
          sourceSwipeId: source.swipeId,
          isCurrent: requestCurrent,
          revoked: requestRevoked,
        );
        _check(requestCurrent);
        return {'revision': revision};
      default:
        throw StateError('invalid');
    }
  }

  Future<Object?> _handleStorage(
    String method,
    Map<String, Object?> params,
    bool Function()? requestCurrent,
  ) {
    if (requestCurrent == null) throw StateError('unavailable');
    final frozen = Map<String, Object?>.of(params);
    final next = _storageWrites.then(
      (_) => _writeStorage(method, frozen, requestCurrent),
    );
    _storageWrites = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<Object?> _writeStorage(
    String method,
    Map<String, Object?> params,
    bool Function()? requestCurrent,
  ) async {
    _check(requestCurrent);
    final epoch = params['expectedEpoch'];
    if (epoch is! int || epoch != _storageEpoch) throw StateError('stale');
    await prepareStorage();
    _check(requestCurrent);
    final session = _session!;
    final repo = storageRepository;
    if (repo == null) throw StateError('unavailable');
    if (method == 'storage.reset') {
      _keys(params, const {'expectedEpoch'});
      // A reset is serialized after all earlier writes, including a write whose
      // reply was lost. Never unlock using the old in-memory table.
      _storageNeedsReset = true;
      try {
        final loaded = await repo.readAll(session.id);
        _check(requestCurrent);
        _localStorage = Map<String, String>.unmodifiable(loaded);
        _storageRevision++;
        _storageReady = true;
        _storageNeedsReset = false;
        return {
          'entries': Map<String, String>.of(_localStorage),
          'revision': _storageRevision,
          'ready': true,
          'needsReset': false,
        };
      } on Object {
        _storageNeedsReset = true;
        rethrow;
      }
    }
    if (!_storageReady || _storageNeedsReset) {
      throw StateError('storage_needs_reset');
    }
    final revision = params['expectedRevision'];
    if (revision is! int || revision != _storageRevision) {
      throw StateError('stale');
    }
    final map = Map<String, String>.of(_localStorage);
    final Future<void> Function() persist;
    switch (method) {
      case 'storage.set':
        _keys(params, const {
          'key',
          'value',
          'expectedEpoch',
          'expectedRevision',
        });
        final key = params['key'];
        final value = params['value'];
        if (key is! String || value is! String || key.isEmpty) {
          throw StateError('invalid');
        }
        map[key] = value;
        persist = () => repo.setItem(session.id, key, value);
      case 'storage.remove':
        _keys(params, const {'key', 'expectedEpoch', 'expectedRevision'});
        final key = params['key'];
        if (key is! String || key.isEmpty) throw StateError('invalid');
        map.remove(key);
        persist = () => repo.removeItem(session.id, key);
      case 'storage.clear':
        _keys(params, const {'expectedEpoch', 'expectedRevision'});
        map.clear();
        persist = () => repo.clear(session.id);
      default:
        throw StateError('unavailable');
    }
    try {
      await persist();
      _check(requestCurrent);
      _localStorage = Map<String, String>.unmodifiable(map);
      _storageRevision++;
      return {'ok': true, 'revision': _storageRevision};
    } on Object {
      // Persistence may have committed before cancellation/error. Freeze the
      // mirror until reset reads the actual store instead of guessing rollback.
      _storageNeedsReset = true;
      rethrow;
    }
  }

  Future<Map<String, Object?>> _getLegacyWorldbookPage(
    Map<String, Object?> params,
    bool Function() requestCurrent,
  ) async {
    TavernProtocol.keys(
      params,
      params.containsKey('revision')
          ? const {'name', 'options', 'offset', 'revision'}
          : const {'name', 'options', 'offset'},
    );
    final name = params['name'];
    final offset = params['offset'];
    final revision = params['revision'];
    final options = _map(params['options']);
    _keys(options, const {'filter'});
    final filter = options['filter'];
    if (name is! String ||
        !ChatCardWorldbookReader.isValidName(name) ||
        offset is! int ||
        offset < 0 ||
        offset > ChatCardWorldbookReader.maxBookEntries ||
        (params.containsKey('revision') &&
            (revision is! String ||
                revision.isEmpty ||
                revision.length > 128)) ||
        (options.containsKey('filter') &&
            filter != 'none' &&
            filter is! Map<String, Object?>)) {
      TavernProtocol.fail(TavernError.invalid);
    }
    final reader = await _requireWorldbookReader(requestCurrent);
    final book = reader.bookForName(name);
    if (book == null) TavernProtocol.fail(TavernError.unavailable);
    final entries = _lorebookEntries(book);
    final page = await reader.getProjectedPage(
      name,
      entries: filter is Map<String, Object?>
          ? entries
                .where(
                  (entry) => filter.entries.every(
                    (condition) =>
                        entry.containsKey(condition.key) &&
                        jsonEncode(_canonical(entry[condition.key])) ==
                            jsonEncode(_canonical(condition.value)),
                  ),
                )
                .toList()
          : entries,
      options: _canonical(options) as Map<String, Object?>,
      offset: offset,
      revision: revision as String?,
      requestCurrent: requestCurrent,
    );
    await Future<void>(() {});
    _check(requestCurrent);
    if (_worldbookScopeCurrent?.call() != true) throw StateError('stale');
    return page;
  }

  Future<Object?> _readWorldbooks(
    String method,
    Map<String, Object?> params,
    bool Function()? requestCurrent,
  ) async {
    final session = _session!;
    final selection = session.resources;
    final settings = session.worldbookSettings;
    _keys(params, switch (method) {
      'worldbook.entries' => const {'name', 'options'},
      'worldbook.character' => const {'options'},
      _ => const <String>{},
    });
    final options = _map(params['options'] ?? <String, Object?>{});
    if (method == 'worldbook.entries') {
      _keys(options, const {'filter'});
      if (params['name'] is! String || (params['name'] as String).isEmpty) {
        throw StateError('invalid');
      }
      if (options.containsKey('filter') &&
          options['filter'] != 'none' &&
          options['filter'] is! Map<String, Object?>) {
        throw StateError('invalid');
      }
    } else if (method == 'worldbook.character') {
      _keys(options, const {'name', 'type'});
      final name = options['name'] ?? 'current';
      if (name != 'current' && name != session.character.name) {
        throw StateError('unavailable');
      }
      if (!const {
        'all',
        'primary',
        'additional',
      }.contains(options['type'] ?? 'all')) {
        throw StateError('invalid');
      }
    }
    if (method == 'worldbook.settings') {
      final effective = settings.effective;
      // ST token-budget/global-selection fields have no truthful Nyx equivalent.
      // Omit them rather than relabel UTF-16 budget as tokens or invent globals.
      return {
        'scan_depth': effective.scanDepth,
        'min_activations': effective.minimumActivations,
        'max_depth': effective.minimumDepthMax,
        'recursive': effective.recursive,
        'case_sensitive': effective.caseSensitive,
        'match_whole_words': effective.matchWholeWords,
        'nyx_scope': 'session',
        'nyx_character_budget': effective.budget,
      };
    }
    final repository = chat.resources;
    if (repository == null) throw StateError('unavailable');
    if (_worldbooksInvalidated || _worldbookScopeCurrent?.call() == false) {
      throw StateError('stale');
    }
    try {
      if (_worldbookPreparation != null) {
        await _worldbookPreparation;
        _check(requestCurrent);
        if (_worldbooksInvalidated || _worldbookScopeCurrent?.call() != true) {
          throw StateError('stale');
        }
      }
      final cachedReader =
          _worldbookReader != null && _worldbookScopeCurrent?.call() == true
          ? _worldbookReader
          : null;
      if (cachedReader != null && method == 'worldbook.entries') {
        final book = cachedReader.bookForName(params['name'] as String);
        if (book != null) {
          final entries = _lorebookEntries(book);
          await Future<void>(() {});
          _check(requestCurrent);
          if (_worldbookScopeCurrent?.call() != true) throw StateError('stale');
          final filter = options['filter'];
          if (filter is Map<String, Object?>) {
            return ChatCardWorldbookReader.copyEntries(
              entries
                  .where(
                    (entry) => filter.entries.every(
                      (condition) =>
                          entry.containsKey(condition.key) &&
                          jsonEncode(_canonical(entry[condition.key])) ==
                              jsonEncode(_canonical(condition.value)),
                    ),
                  )
                  .toList(),
            );
          }
          return ChatCardWorldbookReader.copyEntries(entries);
        }
      }
      final catalog = await repository.loadForCharacter(
        characterId: session.character.id,
        presetId: selection.presetId,
        useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
      );
      await Future<void>(() {});
      _check(requestCurrent);
      if (_worldbooksInvalidated ||
          session.resources != selection ||
          session.worldbookSettings != settings) {
        throw StateError('stale');
      }
      final ids = {?selection.characterWorldbookId, ...selection.worldbookIds};
      final selected = catalog.worldbooks
          .where((book) => ids.contains(book.id))
          .toList();
      if (method == 'worldbook.character') {
        String nameFor(String id) {
          final matches = selected.where((book) => book.id == id);
          if (matches.length != 1) throw StateError('unavailable');
          return matches.single.name;
        }

        final primary = selection.characterWorldbookId;
        return {
          'primary':
              primary == null || !selected.any((book) => book.id == primary)
              ? null
              : nameFor(primary),
          'additional': [
            for (final id in selection.worldbookIds)
              if (id != primary) nameFor(id),
          ],
        };
      }
      final matches = selected.where((book) => book.name == params['name']);
      if (matches.length != 1) throw StateError('unavailable');
      final entries = _lorebookEntries(matches.single);
      final filter = options['filter'];
      if (filter is Map<String, Object?>) {
        return ChatCardWorldbookReader.copyEntries(
          entries
              .where(
                (entry) => filter.entries.every(
                  (condition) =>
                      entry.containsKey(condition.key) &&
                      jsonEncode(_canonical(entry[condition.key])) ==
                          jsonEncode(_canonical(condition.value)),
                ),
              )
              .toList(),
        );
      }
      return ChatCardWorldbookReader.copyEntries(entries);
    } on StateError {
      rethrow;
    } on Object {
      throw StateError('unavailable');
    }
  }

  static List<Map<String, Object?>> _lorebookEntries(Worldbook book) {
    final mapped = TavernResourceDtoMapper.worldbookEntries(book);
    return [
      for (final (index, entry) in book.entries.indexed)
        () {
          final value = mapped[index];
          final strategy = value['strategy']! as Map<String, Object?>;
          final position = value['position']! as Map<String, Object?>;
          final secondary = strategy['keys_secondary']! as Map<String, Object?>;
          if (position['type'] == 'outlet') throw StateError('unavailable');
          return <String, Object?>{
            'uid': value['uid'],
            'display_index': index,
            'comment': entry.name,
            'enabled': entry.enabled,
            'type': strategy['type'],
            'position': position['type'] == 'at_depth'
                ? 'at_depth_as_${position['role']}'
                : position['type'],
            'depth': position['type'] == 'at_depth' ? entry.depth : null,
            'order': entry.order,
            'probability': value['probability'],
            'keys': entry.keys,
            'key': entry.keys,
            'logic': secondary['logic'],
            'filters': entry.secondaryKeys,
            'filter': entry.secondaryKeys,
            'scan_depth': strategy['scan_depth'],
            'case_sensitive': entry.caseSensitive ?? 'same_as_global',
            'match_whole_words': entry.matchWholeWords ?? 'same_as_global',
            'use_group_scoring': entry.compatibility.useGroupScoring,
            'automation_id': entry.compatibility.automationId.isEmpty
                ? null
                : entry.compatibility.automationId,
            'exclude_recursion': entry.excludeRecursion,
            'prevent_recursion': entry.preventRecursion,
            'delay_until_recursion': entry.delayUntilRecursion
                ? entry.recursionDelayLevel
                : false,
            'content': entry.content,
            'group': entry.group,
            'group_prioritized': entry.groupOverride,
            'group_weight': entry.groupWeight,
            'sticky': entry.sticky,
            'cooldown': entry.cooldown,
            'delay': entry.delay,
          };
        }(),
    ];
  }

  static final Future<void> _neverRevoked = Completer<void>().future;

  Future<T> _serializeWrite<T>(
    ChatSession session,
    Future<T> Function(bool Function() isCurrent) operation, {
    required bool Function() isCurrent,
    required Future<void> revoked,
  }) {
    var ended = false;
    final cancellation = revoked.then<void>(
      (_) {
        ended = true;
      },
      onError: (Object _) {
        ended = true;
      },
    );
    bool current() => !ended && _current(isCurrent);
    // 修订和候选只在提交前检查；本次写入可以合法改变它们。
    return _sessionVariableWriter.serialize<T>(
      session,
      () => operation(current),
      isCurrent: current,
      revoked: cancellation,
    );
  }

  Future<Object?> _write(
    String method,
    Map<String, Object?> input,
    int sourceIndex,
    String documentId,
    bool Function() requestCurrent, {
    ChatCardScriptRequestContext? structuralRequest,
    Future<void>? revoked,
  }) {
    _check(requestCurrent);
    final session = _session!;
    final source = session.messageStream.messageAt(sourceIndex);
    if (source == null) throw StateError('stale');
    final params = _safe(input);
    return _serializeWrite<Object?>(
      session,
      (current) => _writeInQueue(
        method,
        params,
        sourceIndex,
        source,
        documentId,
        current,
        structuralRequest: structuralRequest,
      ),
      isCurrent: requestCurrent,
      revoked: revoked ?? structuralRequest?.revoked ?? _neverRevoked,
    );
  }

  Future<Object?> _writeInQueue(
    String method,
    Map<String, Object?> params,
    int sourceIndex,
    ChatMessageRecord source,
    String documentId,
    bool Function() requestCurrent, {
    ChatCardScriptRequestContext? structuralRequest,
  }) async {
    _check(requestCurrent);
    final opId = params['opId'];
    final expected = params['expectedRevision'];
    if (opId is! String ||
        opId.isEmpty ||
        opId.length > 128 ||
        expected is! int ||
        expected < 0) {
      throw StateError('invalid');
    }
    final session = _session!;
    final stream = session.messageStream;
    final queuedSource = stream.messageAt(sourceIndex);
    if (queuedSource == null ||
        queuedSource.id != source.id ||
        queuedSource.swipeId != source.swipeId ||
        queuedSource.candidateIdAt(queuedSource.swipeId) !=
            source.candidateIdAt(source.swipeId)) {
      throw StateError('stale');
    }
    final digest = sha256
        .convert(
          utf8.encode(
            jsonEncode(
              _canonical({
                'method': method,
                'params': params,
                'source': [
                  sourceIndex,
                  source.id,
                  source.candidateIdAt(source.swipeId),
                ],
              }),
            ),
          ),
        )
        .toString();
    final key = (documentId, opId);
    final receipt = _receipts[key];
    if (receipt != null) {
      if (receipt.digest != digest) throw StateError('conflict');
      return {'revision': receipt.revision};
    }
    if (_receipts.length >= 256) throw StateError('limit');
    if (_writing) throw StateError('busy');
    if (session.revision != expected) throw StateError('stale');
    if (!chat.canEditMessages) throw StateError('busy');
    if (structuralRequest != null) {
      final revision = await _commitStructural(
        method,
        params,
        expected,
        structuralRequest,
        source,
      );
      _receipts[key] = (digest: digest, revision: revision);
      return {'revision': revision};
    }
    var next = stream;
    final updates = <ChatMessageRecord>[];
    if (method == 'vars.set') {
      _keys(params, const {'target', 'variables', 'opId', 'expectedRevision'});
      final target = _map(params['target']);
      final values = _safe(_map(params['variables']));
      switch (target['type']) {
        case 'chat':
          _keys(target, const {'type'});
          next = stream.copyWith(
            chatMetadata: {...stream.chatMetadata, 'variables': values},
          );
        case 'message':
          _keys(target, const {'type', 'message_id', 'swipe_id'});
          if (target['message_id'] is! int ||
              target['swipe_id'] is! int ||
              target['message_id'] != sourceIndex ||
              target['swipe_id'] != source.swipeId) {
            throw StateError('unavailable');
          }
          updates.add(
            _patch(source, {'data': values}, sourceIndex, sourceIndex),
          );
        default:
          throw StateError('unavailable');
      }
    } else {
      _keys(params, const {'messages', 'options', 'opId', 'expectedRevision'});
      final options = _map(params['options'] ?? <String, Object?>{});
      _keys(options, const {'refresh'});
      if (!const {
        'none',
        'affected',
        'all',
      }.contains(options['refresh'] ?? 'affected')) {
        throw StateError('invalid');
      }
      final patches = params['messages'];
      if (patches is! List || patches.isEmpty || patches.length > 128) {
        throw StateError('invalid');
      }
      final seen = <int>{};
      for (final item in patches) {
        final patch = _map(item);
        final index = patch['message_id'];
        if (index is! int || !seen.add(index)) throw StateError('invalid');
        final old = stream.messageAt(index);
        if (old == null) throw StateError('invalid');
        updates.add(_patch(old, patch, index, sourceIndex));
      }
    }
    bool current() =>
        _current(requestCurrent) &&
        session.revision == expected &&
        session.messageStream.indexOfId(source.id) == sourceIndex &&
        session.messageStream.messageAt(sourceIndex)?.candidateIdAt(
              source.swipeId,
            ) ==
            source.candidateIdAt(source.swipeId);
    _writing = true;
    try {
      final revision = await chat.commitCardScriptStream(
        next,
        updates: updates,
        expectedRevision: expected,
        isCurrent: current,
      );
      _receipts[key] = (digest: digest, revision: revision);
      return {'revision': revision};
    } finally {
      _writing = false;
    }
  }

  Future<int> _commitStructural(
    String method,
    Map<String, Object?> params,
    int expectedRevision,
    ChatCardScriptRequestContext request,
    ChatMessageRecord source,
  ) async {
    final keys = switch (method) {
      'chat.create' => {'messages'},
      'chat.delete' => {'message_ids'},
      'chat.rotate' => {'begin', 'middle', 'end'},
      _ => throw StateError('unavailable'),
    };
    _keys(params, {...keys, 'options', 'opId', 'expectedRevision'});
    if (!keys.every(params.containsKey)) throw StateError('invalid');
    _check(request.isCurrent);
    final session = _session!;
    final before = session.messageStream;
    const planner = ChatCardStructuralPlan();
    final ChatMessageStream next;
    try {
      final options = params['options'] ?? const <String, Object?>{};
      MessageApiMapper.refreshOptions(
        options,
        insertion: method == 'chat.create',
      );
      final count = before.messages.length;
      next = switch (method) {
        'chat.create' => planner.create(
          before,
          _newMessages(params['messages'], session),
          insertBefore: MessageApiMapper.insertionIndex(_map(options), count),
        ),
        'chat.delete' => planner.delete(
          before,
          MessageApiMapper.deletionIds(params['message_ids'], count),
        ),
        'chat.rotate' => planner.rotate(
          before,
          begin: MessageApiMapper.integer(params['begin']),
          middle: MessageApiMapper.integer(params['middle']),
          end: MessageApiMapper.integer(params['end']),
        ),
        _ => throw StateError('unavailable'),
      };
    } on MessageApiFailure catch (failure) {
      throw StateError(failure.code.name);
    } on ChatSessionFailure {
      throw StateError('invalid');
    }
    // The current script mirror requires an increasing durable revision.
    if (identical(next, before)) throw StateError('unavailable');
    final confirm = confirmStructural;
    if (confirm == null) throw StateError('unavailable');
    final beforeIds = before.messages
        .map((message) => message.id)
        .toList(growable: false);
    final afterIds = next.messages
        .map((message) => message.id)
        .toList(growable: false);
    final affected = <String>{
      ...beforeIds.where((id) => !afterIds.contains(id)),
      ...afterIds.where((id) => !beforeIds.contains(id)),
    };
    if (method == 'chat.rotate') {
      for (var index = 0; index < beforeIds.length; index++) {
        if (beforeIds[index] != afterIds[index]) {
          affected.add(beforeIds[index]);
          affected.add(afterIds[index]);
        }
      }
    }
    final approved = await confirm(
      ChatCardStructuralRequestProposal._(
        method: method,
        expectedRevision: expectedRevision,
        affectedMessageIds: affected.toList(growable: false),
        beforeMessageIds: beforeIds,
        afterMessageIds: afterIds,
        newMessages: [
          for (final message in next.messages)
            if (!beforeIds.contains(message.id))
              ChatCardStructuralMessageSummary(
                role: message.role.value,
                name: message.name,
                hidden: message.hidden,
                text: message.mes,
                swipeCount: message.swipes.length,
              ),
        ],
      ),
      isCurrent: request.isCurrent,
      revoked: request.revoked,
    );
    _check(request.isCurrent);
    if (!approved) throw StateError('denied');
    if (session.revision != expectedRevision ||
        !_sourceMatches(request.messageIndex, source)) {
      throw StateError('stale');
    }
    _writing = true;
    try {
      final revision = await chat.commitCardScriptStructure(
        next,
        sessionId: session.id,
        expectedRevision: expectedRevision,
        sourceIndex: request.messageIndex,
        sourceId: source.id,
        sourceSwipeId: source.swipeId,
        isCurrent: request.isCurrent,
      );
      if (revision != expectedRevision + 1 ||
          session.revision != revision ||
          session.savedRevision != revision ||
          session.saveFailed) {
        throw StateError('save_failed');
      }
      return revision;
    } finally {
      _writing = false;
    }
  }

  static List<ChatMessageRecord> _newMessages(
    Object? input,
    ChatSession session,
  ) {
    final raw = MessageApiMapper.list(input, 128);
    if (raw.isEmpty) throw StateError('invalid');
    for (final item in raw) {
      final value = _map(item);
      _keys(value, const {
        'name',
        'role',
        'is_hidden',
        'message',
        'data',
        'extra',
        'swipe_id',
        'swipes',
        'swipes_data',
        'swipes_info',
      });
      if (!const {'system', 'user', 'assistant'}.contains(value['role']) ||
          (value.containsKey('is_hidden') && value['is_hidden'] is! bool) ||
          (value.containsKey('message') && value['message'] is! String)) {
        throw StateError('invalid');
      }
    }
    final createdAt = DateTime.now().toUtc();
    return [
      for (final draft in MessageApiMapper.drafts(raw))
        _newMessage(draft, session, createdAt),
    ];
  }

  static ChatMessageRecord _newMessage(
    MessageApiDraft draft,
    ChatSession session,
    DateTime createdAt,
  ) {
    final patch = draft.patch;
    final texts = patch.swipes ?? [patch.message!];
    final swipe = patch.swipeId ?? 0;
    if (swipe < 0 ||
        swipe >= texts.length ||
        (patch.message != null && patch.message != texts[swipe])) {
      throw StateError('invalid');
    }
    return ChatMessageRecord(
      id: 'msg-card-${newOpaqueId()}',
      role: draft.role,
      name:
          patch.name ??
          (draft.role.value == 'user'
              ? session.macros.userName
              : session.character.name),
      hidden: patch.hidden ?? false,
      mes: texts[swipe],
      createdAt: createdAt,
      swipes: texts,
      swipeId: swipe,
      variables: _newCandidateMaps(
        patch.swipesData,
        patch.variables,
        texts.length,
        swipe,
      ),
      swipeInfo: _newCandidateMaps(
        patch.swipeInfo,
        patch.extra,
        texts.length,
        swipe,
      ),
    );
  }

  static List<Map<String, Object?>> _newCandidateMaps(
    List<Map<String, Object?>?>? supplied,
    Map<String, Object?>? selected,
    int count,
    int swipe,
  ) {
    if (supplied == null) {
      return [for (var i = 0; i < count; i++) i == swipe ? selected ?? {} : {}];
    }
    if (supplied.length != count ||
        supplied.any((value) => value == null) ||
        (selected != null && !_sameJson(supplied[swipe], selected))) {
      throw StateError('invalid');
    }
    return [for (final value in supplied) value!];
  }

  ChatMessageRecord _patch(
    ChatMessageRecord old,
    Map<String, Object?> patch,
    int index,
    int sourceIndex,
  ) {
    _keys(patch, const {
      'message_id',
      'message',
      'name',
      'role',
      'is_hidden',
      'swipe_id',
      'swipes',
      'swipes_data',
      'swipes_info',
      'data',
      'extra',
    });
    if (patch.containsKey('role') && patch['role'] != old.role.value) {
      throw StateError('unavailable');
    }
    try {
      final decoded = MessageApiMapper.patch({...patch, 'message_id': index});
      final texts = [...(decoded.swipes ?? old.swipes)];
      if (texts.isEmpty) throw StateError('invalid');
      if (texts.length != old.swipes.length) throw StateError('unavailable');
      final swipe = decoded.swipeId ?? old.swipeId;
      if (swipe < 0 || swipe >= texts.length) throw StateError('invalid');
      final text = decoded.message;
      if (text != null) {
        if (decoded.swipes != null && texts[swipe] != text) {
          throw StateError('invalid');
        }
        texts[swipe] = text;
      }
      final canWriteData = index == sourceIndex && swipe == old.swipeId;
      final variables = _candidateMaps(
        old.variables,
        decoded.swipesData,
        decoded.variables,
        swipe,
        canWriteData,
      );
      final info = _candidateMaps(
        old.swipeInfo,
        decoded.swipeInfo,
        decoded.extra,
        swipe,
        canWriteData,
      );
      final hidden = decoded.hidden ?? old.hidden;
      final changedIndexes = <int>[
        for (var i = 0; i < texts.length; i++)
          if (texts[i] != old.swipes[i]) i,
      ];
      final textChanged = changedIndexes.isNotEmpty;
      final textOnlyEdit =
          textChanged &&
          hidden == old.hidden &&
          swipe == old.swipeId &&
          changedIndexes.every((index) => index == old.swipeId);
      if (hidden != old.hidden || swipe != old.swipeId || textChanged) {
        _checkProjection(old, texts, swipe, textOnlyEdit: textOnlyEdit);
      }
      return ChatMessageRecord(
        id: old.id,
        role: old.role,
        name: decoded.name ?? old.name,
        hidden: hidden,
        mes: texts[swipe],
        createdAt: old.createdAt,
        swipes: texts,
        candidateIds: ChatCandidateIdentity.forSlotUpdate(
          old.candidateIds, texts.length,
          replaceAll: decoded.swipes != null && !_sameJson(decoded.swipes, old.swipes),
        ),
        swipeId: swipe,
        variables: variables,
        swipeInfo: info,
        extra: old.extra,
      );
    } on MessageApiFailure catch (failure) {
      throw StateError(failure.code.name);
    } on ChatSessionFailure {
      throw StateError('invalid');
    }
  }

  void _checkProjection(
    ChatMessageRecord old,
    List<String> texts,
    int swipe, {
    required bool textOnlyEdit,
  }) {
    final stream = _session!.messageStream;
    if (stream.openingMessageId == old.id &&
        stream.openingVisibility == ChatMessageVisibility.deleted) {
      throw StateError('unavailable');
    }
    for (final link in stream.turnLinks) {
      if (link.userMessageId == old.id) {
        if (link.state.userVisibility == ChatMessageVisibility.deleted ||
            texts[swipe].trim().isEmpty ||
            (_session.restoredTurnId == link.state.id &&
                texts[swipe].trim() != _session.draft.trim())) {
          // The owner does not update draft/restoredTurnId, and the legacy
          // single-reply codec requires a nonblank live user message.
          throw StateError('unavailable');
        }
      }
      if (link.assistantMessageId != old.id) continue;
      // The owner's replacement helper uses positional reply state. A legacy
      // selected-only projection cannot safely attribute that state to every
      // candidate; do not let a patch turn a tombstone back into a live reply.
      if (link.state.assistantVisibility == ChatMessageVisibility.deleted ||
          link.state.replies.length != old.swipes.length) {
        throw StateError('unavailable');
      }
      for (var i = 0; i < texts.length; i++) {
        if (texts[i] == old.swipes[i]) continue;
        final reply = link.state.replies[i];
        final nextStatus = texts[i].trim().isEmpty
            ? ChatTurnStatus.stopped
            : ChatTurnStatus.complete;
        // 正文编辑保留回复状态和冻结元数据；swipe/显隐仍执行原限制。
        if (!textOnlyEdit &&
            (reply.status != nextStatus ||
                reply.failure != null ||
                reply.routing != null ||
                reply.resourcePins != null ||
                reply.sampling != null)) {
          throw StateError('unavailable');
        }
      }
    }
  }

  static List<Map<String, Object?>> _candidateMaps(
    List<Map<String, Object?>> old,
    List<Map<String, Object?>?>? supplied,
    Map<String, Object?>? selected,
    int swipe,
    bool canWriteSelected,
  ) {
    if (selected != null && !canWriteSelected) {
      throw StateError('unavailable');
    }
    if (supplied != null &&
        (supplied.length != old.length ||
            supplied.any((value) => value == null))) {
      // Null/absent provenance cannot survive this document model. Never
      // normalize a requested null to an empty map and report success.
      throw StateError('invalid');
    }
    if (supplied != null &&
        selected != null &&
        !_sameJson(supplied[swipe], selected)) {
      throw StateError('invalid');
    }
    final result = [...old];
    if (supplied != null) {
      for (var i = 0; i < old.length; i++) {
        final value = supplied[i]!;
        if (_sameJson(value, old[i])) continue;
        if (!canWriteSelected || i != swipe) throw StateError('unavailable');
        result[i] = value;
      }
    }
    if (selected != null) result[swipe] = selected;
    return result;
  }

  static bool _sameJson(Object? left, Object? right) =>
      jsonEncode(_canonical(left)) == jsonEncode(_canonical(right));

  static void _keys(Map<String, Object?> value, Set<String> allowed) {
    if (value.keys.any((key) => !allowed.contains(key))) {
      throw StateError('unavailable');
    }
  }

  static Map<String, Object?> _map(Object? value) {
    if (value is! Map<String, Object?>) throw StateError('invalid');
    return value;
  }

  static Map<String, Object?> _safe(Map<String, Object?> value) {
    try {
      return VariableValues(value).entries;
    } on Object {
      throw StateError('invalid');
    }
  }

  static Object? _canonical(Object? value) {
    if (value is Map<String, Object?>) {
      final keys = value.keys.toList()..sort();
      return {for (final key in keys) key: _canonical(value[key])};
    }
    if (value is List) return value.map(_canonical).toList(growable: false);
    return value;
  }
}

/// Bounded in-memory draft. Chunks never reach the resource catalog.
final class _CardWorldbookTransaction {
  _CardWorldbookTransaction({
    required this.id,
    required this.documentId,
    required this.document,
    required this.messageIndex,
    required this.name,
    required this.revision,
    required this.total,
    required this.scopeCurrent,
  });

  static const lifetime = Duration(seconds: 30);
  final String id;
  final String documentId;
  final ChatCardEventDocumentIdentity? document;
  final int messageIndex;
  final String name;
  final String revision;
  final int total;
  final bool Function() scopeCurrent;
  final patches = <Map<String, Object?>>[];
  final _uids = <int>{};
  final _age = Stopwatch()..start();
  final closed = Completer<void>();
  Timer? timer;
  void Function()? stopWatching;
  bool committing = false;
  int _bytes = 2;
  int _chunks = 0;

  bool isCurrent() {
    if (closed.isCompleted || _age.elapsed >= lifetime) return false;
    try {
      return scopeCurrent();
    } catch (_) {
      return false;
    }
  }

  void append(int offset, List<Object?> values) {
    if (offset != patches.length ||
        values.isEmpty ||
        offset + values.length > total) {
      TavernProtocol.fail(TavernError.invalid);
    }
    if (++_chunks > 256) TavernProtocol.fail(TavernError.limit);
    for (final patch in ChatCardWorldbookPatch.freezeSparse(values)) {
      if (!_uids.add(patch['uid']! as int)) {
        TavernProtocol.fail(TavernError.invalid);
      }
      _bytes +=
          utf8.encode(jsonEncode(patch)).length + (patches.isEmpty ? 0 : 1);
      if (_bytes > ChatCardWorldbookPatch.maxSparseBytes) {
        TavernProtocol.fail(TavernError.limit);
      }
      patches.add(patch);
    }
  }

  void close() {
    if (closed.isCompleted) return;
    timer?.cancel();
    stopWatching?.call();
    stopWatching = null;
    patches.clear();
    closed.complete();
  }
}

/// Combines the native request with this host activation. Revocation is
/// synchronous for CAS checks and asynchronous for suspended owner work.
final class _CardScriptRequestLease {
  _CardScriptRequestLease(this._native, this._activationCurrent)
    : _lifetime = _native.deadline.difference(DateTime.now()) {
    _timer = Timer(_lifetime.isNegative ? Duration.zero : _lifetime, revoke);
    // finished request and its host without waiting for the document to end.
    void Function()? notify = revoke;
    _detach = () => notify = null;
    unawaited(
      _native.revoked.then<void>(
        (_) => notify?.call(),
        onError: (Object _) {
          notify?.call();
        },
      ),
    );
  }

  final ChatCardScriptRequestContext _native;
  final bool Function() _activationCurrent;
  final Duration _lifetime;
  final _age = Stopwatch()..start();
  final _revoked = Completer<void>();
  late final Timer _timer;
  late final void Function() _detach;
  bool _ended = false;

  Future<void> get revoked => _revoked.future;

  bool isCurrent() {
    if (_ended) return false;
    try {
      if (_age.elapsed < _lifetime &&
          DateTime.now().isBefore(_native.deadline) &&
          _native.isCurrent() &&
          _activationCurrent() &&
          !_ended) {
        return true;
      }
    } on Object {
      // A failing trusted lease check cannot authorize effects.
    }
    revoke();
    return false;
  }

  void revoke() {
    if (_ended) return;
    finish();
    _revoked.complete();
  }

  void finish() {
    _ended = true;
    _timer.cancel();
    _detach();
  }
}
