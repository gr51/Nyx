// 将获准的角色卡脚本连接到当前会话，按真实消息候选归属校验并持久化有界写入。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/core/platform/compatibility/compatibility_script_lease.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_protocol.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_resource_dto_mapper.dart';
import 'package:nyx/features/tavern_kernel/data/services/message_api_mapper.dart';

import '../../domain/models/chat_resource_selection.dart';

import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_reply.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_session_failure.dart';
import '../../domain/models/chat_message_stream.dart';
import '../../domain/services/chat_card_structural_plan.dart';
import '../../domain/services/message_api/message_api_failure.dart';
import '../../domain/services/message_api/message_api_patch.dart';
import '../../domain/variables/variable_address.dart';
import '../../domain/variables/variable_values.dart';
import '../view_models/chat_session_settings_token.dart';
import '../view_models/chat_view_model.dart';
import 'chat_card_generation_host.dart';
import 'chat_card_worldbook_reader.dart';

/// Supplied by the application from the native request lease, never decoded
/// from [ChatCardScriptHost.dispatchTrusted]'s script parameters. [isCurrent]
/// must become false synchronously when the lease ends. [revoked] also wakes
/// work suspended in approval, planning, persistence or transport.
final class ChatCardScriptRequestContext {
  const ChatCardScriptRequestContext({
    required this.messageIndex,
    required this.documentId,
    required this.isCurrent,
    required this.deadline,
    required this.revoked,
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
    required this.messageIndex,
    required this.documentId,
    required this.isCurrent,
    required this.deadline,
    required this.revoked,
    required this._nativeLease,
  });

  final int messageIndex;
  final String documentId;
  final bool Function() isCurrent;
  final DateTime deadline;
  final Future<void> revoked;
  final CompatibilityScriptLease? _nativeLease;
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
final class ChatCardScriptHost {
  ChatCardScriptHost({
    required this.chat,
    required this._isCurrent,
    required this._isAuthorized,
    this.onGenerationRequest,
    this._generationCoordinator,
    this._enableStructuralWrites = false,
    this.onResourcesChanged,
  }) : _session = chat.currentSession,
       _token = chat.captureSettings();

  final ChatViewModel chat;
  final bool Function() _isCurrent;
  final bool Function() _isAuthorized;
  final ChatSession? _session;
  final ChatSessionSettingsToken? _token;

  /// Reserved for future approved UI wiring; never invoked by this host.
  final Future<Object?> Function(String method, Map<String, Object?> params)?
  onGenerationRequest;

  /// Owned by this activation; [dispose] closes pending approvals and jobs.
  final ChatCardGenerationHost? _generationCoordinator;
  final bool _enableStructuralWrites;
  final _requests = <_CardScriptRequestLease>{};
  final _receipts = <(String, String), ({String digest, int revision})>{};
  bool _writing = false;
  bool _revoked = false;

  final void Function()? onResourcesChanged;
  StreamSubscription<void>? _resourceChanges;
  bool Function()? _worldbookScopeCurrent;
  ChatCardWorldbookReader? _worldbookReader;
  Future<void>? _worldbookPreparation;
  bool _worldbooksInvalidated = false;
  bool _listeningForSelection = false;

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
  Future<void> prepareWorldbooks() =>
      _worldbookPreparation ??= _prepareWorldbooks();

  Future<void> _prepareWorldbooks() async {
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
        (_) => _invalidateWorldbooks(),
        onError: (Object _) => _invalidateWorldbooks(),
        onDone: _invalidateWorldbooks,
      );
      chat.addListener(_checkWorldbookSelection);
      _listeningForSelection = true;
      final reader = await ChatCardWorldbookReader.load(
        repository: repository,
        selection: selection,
        isCurrent: scopeCurrent,
        requestCurrent: () => pending,
      ).timeout(const Duration(seconds: 5));
      if (scopeCurrent()) _worldbookReader = reader;
    } on Object {
      // The detached catalog is optional. Do not publish partial or late data.
    } finally {
      pending = false;
    }
  }

  void _checkWorldbookSelection() {
    if (_worldbookScopeCurrent?.call() == false) _invalidateWorldbooks();
  }

  void _invalidateWorldbooks() {
    if (!_current() || _worldbooksInvalidated) return;
    _worldbooksInvalidated = true;
    _worldbookReader = null;
    onResourcesChanged?.call();
  }

  /// Permanently ends this activation, including catalog observation and reads.
  void dispose() {
    if (_revoked) return;
    _revoked = true;
    _generationCoordinator?.close();
    for (final request in _requests) {
      request.revoke();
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

  Map<String, Object?> _worldbookSnapshot() {
    final reader = _worldbookReader;
    if (reader == null || _worldbookScopeCurrent?.call() != true) {
      return const {
        'status': 'unavailable',
        'names': <String>[],
        'character': {'primary': null, 'additional': <String>[]},
        'chat': {'status': 'unavailable', 'name': null},
      };
    }
    Map<String, Object?> chatBinding;
    try {
      chatBinding = {
        'status': 'ready',
        'name': reader.getChatWorldbookName('current'),
      };
    } on KernelFailure {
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
    final reader = _worldbookReader;
    if (reader == null || _worldbookScopeCurrent?.call() != true) {
      throw StateError('unavailable');
    }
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
    } on KernelFailure catch (failure) {
      throw StateError(failure.code.name);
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
    final character = active
        ?.values[VariableAddress.character(session.character.id)]
        ?.entries;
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
      'variables': {'chat': stream.chatVariables, 'character': ?character},
      'context': {
        'userName': session.macros.userName,
        'characterName': session.character.name,
        'worldbooks': _worldbookSnapshot(),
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
  }) async {
    _check();
    if (_requests.length >= 16) throw StateError('busy');
    _validateDocument(request.documentId);
    final session = _session!;
    if (request._nativeLease != null &&
        request._nativeLease.identity.sessionId != session.id) {
      throw StateError('stale');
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
        case 'generate.start':
        case 'generate.raw':
        case 'generate.cancel':
          final coordinator = _generationCoordinator;
          if (coordinator == null) throw StateError('unavailable');
          _check(sourceCurrent);
          work = _generate(method, params, coordinator, scoped);
        default:
          _check(sourceCurrent);
          work = dispatch(
            method,
            params,
            messageIndex: request.messageIndex,
            documentId: request.documentId,
            requestCurrent: method == 'chat.set' || method == 'vars.set'
                ? lease.isCurrent
                : sourceCurrent,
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

  Future<Object?> dispatch(
    String method,
    Map<String, Object?> params, {
    required int messageIndex,
    required String documentId,
    bool Function()? requestCurrent,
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
        if (!await chat.flush()) throw StateError('save_failed');
        _check(requestCurrent);
        if (params['revision'] != _session.revision) throw StateError('stale');
        return {'revision': _session.revision};
      case 'chat.set':
      case 'vars.set':
        if (requestCurrent == null) throw StateError('unavailable');
        return _write(method, params, messageIndex, documentId, requestCurrent);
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
      case 'worldbook.entries':
      case 'worldbook.character':
      case 'worldbook.settings':
        return _readWorldbooks(method, _safe(params), requestCurrent);
      case 'generate.start':
      case 'generate.raw':
      case 'generate.cancel':
      case 'slash.trigger':
        // A supplied callback is not UI approval or end-to-end cancellation.
        throw StateError('unavailable');
      default:
        throw StateError('unavailable');
    }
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
    try {
      final catalog = await repository.loadForCharacter(
        characterId: session.character.id,
        presetId: selection.presetId,
        useDefaultPreset: selection.presetMode == ChatPresetMode.inherit,
      );
      _check(requestCurrent);
      if (session.resources != selection ||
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
        return KernelProtocol.copyJson(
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
      return KernelProtocol.copyJson(entries);
    } on StateError {
      rethrow;
    } on Object {
      throw StateError('unavailable');
    }
  }

  static List<Map<String, Object?>> _lorebookEntries(Worldbook book) {
    final mapped = KernelResourceDtoMapper.worldbookEntries(book);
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

  Future<Object?> _write(
    String method,
    Map<String, Object?> input,
    int sourceIndex,
    String documentId,
    bool Function() requestCurrent, {
    ChatCardScriptRequestContext? structuralRequest,
  }) async {
    final params = _safe(input);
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
    final source = stream.messageAt(sourceIndex);
    if (source == null) throw StateError('stale');
    final digest = sha256
        .convert(
          utf8.encode(
            jsonEncode(
              _canonical({
                'method': method,
                'params': params,
                'source': [sourceIndex, source.id],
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
        _current(requestCurrent) && _sourceMatches(sourceIndex, source);
    _writing = true;
    try {
      final revision = await chat.commitCardScriptStream(
        next,
        updates: updates,
        expectedRevision: expected,
        isCurrent: current,
      );
      // The write may intentionally change its source swipe. The owner checked
      // that old attribution through durable publication; do not check it again.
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
      if (hidden != old.hidden ||
          swipe != old.swipeId ||
          !_sameJson(texts, old.swipes)) {
        _checkProjection(old, texts, swipe);
      }
      return ChatMessageRecord(
        id: old.id,
        role: old.role,
        name: decoded.name ?? old.name,
        hidden: hidden,
        mes: texts[swipe],
        createdAt: old.createdAt,
        swipes: texts,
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

  void _checkProjection(ChatMessageRecord old, List<String> texts, int swipe) {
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
        // _replaceNativeRecord creates a fresh reply state for edited text.
        // Refuse to silently erase frozen source metadata or change status;
        // clearing old MVU text authorization is the only allowed state loss.
        if (reply.status != nextStatus ||
            reply.failure != null ||
            reply.routing != null ||
            reply.resourcePins != null ||
            reply.sampling != null) {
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

/// Combines the native request with this host activation. Revocation is
/// synchronous for CAS checks and asynchronous for suspended owner work.
final class _CardScriptRequestLease {
  _CardScriptRequestLease(this._native, this._activationCurrent)
    : _lifetime = _native.deadline.difference(DateTime.now()) {
    _timer = Timer(_lifetime, revoke);
    // The native signal may be document long. Drop its reference to a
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
