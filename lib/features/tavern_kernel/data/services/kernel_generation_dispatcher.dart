// 将授权 session/frame/epoch/capability 绑定到真实生成服务与 flush 栅栏。
import 'dart:async';
import 'dart:math';

import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_request.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_signal.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/services/chat_generation_service.dart';

import '../../../stories/data/services/chat_generation_request_dto.dart';
import '../../../stories/domain/services/chat_generation_prompt_planner.dart';
import 'kernel_generation_host.dart';
import 'kernel_host_bridge.dart';

final class KernelGenerationDispatcher {
  factory KernelGenerationDispatcher({
    required KernelGenerationScope scope,
    required KernelGenerationHost host,
    required ChatGenerationService generations,
    required Future<int> Function(KernelWriteLease lease) flush,
  }) => KernelGenerationDispatcher._(scope, host, generations, flush);

  KernelGenerationDispatcher._(
    this.scope,
    this.host,
    this.generations,
    this._flush,
  );

  final KernelGenerationScope scope;
  final KernelGenerationHost host;
  final ChatGenerationService generations;
  final Future<int> Function(KernelWriteLease lease) _flush;
  final Map<String, _GenerationLease> _operations = {};
  final Set<_GenerationLease> _preparing = {};
  final Map<String, _CompletedGeneration> _completedResults = {};
  final Random _random = Random.secure();
  late final String _injectionTarget = List.generate(
    24,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  bool _disposed = false;
  int _completedBytes = 0;

  String get targetTurnId => _injectionTarget;

  Set<String> get registeredInjectionIds {
    _checkAvailable();
    return generations.injections.snapshot(_injectionTarget).map((prompt) => prompt.id).toSet();
  }

  /// Start consumes input synchronously and returns a host-generated ID before
  /// the flush barrier or single-subscription signal stream can complete.
  String start(Map<String, Object?> input, {
    void Function(Map<String, Object?> signal)? onEvent,
  }) => _startRequest(input, includeHistory: true, onEvent: onEvent);

  /// Raw requests omit trusted session and preset history entirely.
  String startRaw(Map<String, Object?> input, {
    void Function(Map<String, Object?> signal)? onEvent,
  }) => _startRequest(input, includeHistory: false, onEvent: onEvent);

  String _startRequest(Map<String, Object?> input, {
    required bool includeHistory,
    void Function(Map<String, Object?> signal)? onEvent,
  }) {
    _checkAvailable();
    // An abandoned host future remains charged until it actually resolves;
    // cancellation cannot be used to create an unlimited detached run backlog.
    if (_operations.length >= ChatGenerationService.maxConcurrent ||
        _preparing.length >= ChatGenerationService.maxConcurrent) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    final decoded = _decodeConfig(input, includeHistory: includeHistory);
    // start's acknowledgement is the mutation ordering boundary. Freeze the
    // registry now, before flush/host preparation can yield to uninject or a
    // replacement, and consume once entries only for this accepted snapshot.
    final registered = generations.injections.snapshot(_injectionTarget);
    final config = _GenerationConfig(
      includeHistory: decoded.includeHistory,
      userInput: decoded.userInput,
      request: ChatGenerationRequest(
        orderedPrompts: decoded.request.orderedPrompts,
        overrides: decoded.request.overrides,
        injects: [...registered, ...decoded.request.injects],
        customApi: decoded.request.customApi,
      ),
    );
    final lease = _GenerationLease(onEvent);
    String id;
    do {
      id = List.generate(24, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    } while (_operations.containsKey(id) || _completedResults.containsKey(id));
    lease.localId = id;
    lease.onSettled = _rememberCompletion;
    _operations[lease.localId] = lease;
    _preparing.add(lease);
    generations.injections.consume(_injectionTarget, registered);
    unawaited(_run(lease, config));
    return lease.localId;
  }

  /// One awaited barrier per generation; a failed flush prevents admission.
  Future<String?> generate(Map<String, Object?> input, {
    void Function(Map<String, Object?> signal)? onEvent,
  }) async {
    final id = start(input, onEvent: onEvent);
    return result(id);
  }

  Future<String?> generateRaw(Map<String, Object?> input, {
    void Function(Map<String, Object?> signal)? onEvent,
  }) async {
    final id = startRaw(input, onEvent: onEvent);
    return result(id);
  }

  /// Consumes a completed receipt, retained for two minutes subject to a
  /// 64-entry / 4 MiB UTF-16 budget. Active slots are released at settlement,
  /// independently of whether a caller ever requests this result.
  Future<String?> result(String generationId) async {
    if (!_scopeCurrent(null)) {
      return null;
    }
    final operation = _operations[generationId];
    if (operation != null) {
      if (!_scopeCurrent(null)) {
        return null;
      }
      final value = await operation.completion.future;
      _forgetCompletion(generationId);
      return _scopeCurrent(null) ? value : null;
    }
    final completed = _forgetCompletion(generationId);
    if (completed == null || completed.expiresAt.isBefore(DateTime.now())) {
      return null;
    }
    return completed.value;
  }

  /// Idempotently stop this bridge's active job only. Unknown and ended IDs
  /// return false; another renderer can never name a generated id in advance.
  bool stop(String generationId) {
    final lease = _operations[generationId];
    if (lease == null || lease.completion.isCompleted || lease.cancelled) {
      return false;
    }
    lease.cancelled = true;
    lease.flushLease?.cancel();
    _forgetActive(lease);
    lease.settle(null);
    final hostId = lease.hostId;
    if (hostId != null) {
      generations.cancel(hostId);
    }
    if (_scopeCurrent(null) && !lease.endedNotified) {
      if (!lease.terminalNotified) {
        _notify(lease, 'stopped', const {}, allowCancelled: true);
      }
      _notify(lease, 'ended', {'text': lease.text.toString()}, allowCancelled: true);
    }
    return true;
  }

  bool uninject(String targetTurnId, String id) {
    _checkAvailable();
    _requireOwnedTurn(targetTurnId);
    return generations.injections.uninject(targetTurnId, id);
  }

  void injectPrompts(String targetTurnId, List<ChatPromptInjection> prompts) {
    _checkAvailable();
    _requireOwnedTurn(targetTurnId);
    generations.injections.inject(targetTurnId, prompts);
  }

  Future<void> _run(
    _GenerationLease lease,
    _GenerationConfig config,
  ) async {
    ChatManagedGeneration? generation;
    StreamSubscription<ChatGenerationSignal>? subscription;
    var hasText = false;
    try {
      final flushLease = KernelWriteLease();
      lease.flushLease = flushLease;
      final revision = await _flush(flushLease);
      _checkLease(lease);
      flushLease.check();
      final input = await host.resolveGeneration(
        scope: scope,
        revision: revision,
        includeHistory: config.includeHistory,
        lease: flushLease,
      );
      _checkLease(lease);
      flushLease.check();
      if (input == null) {
        throw const ChatFailure(ChatFailureKind.notConfigured);
      }
      if (input.revision != revision ||
          (!config.includeHistory && input.messages.isNotEmpty)) {
        throw const ChatFailure(ChatFailureKind.interrupted);
      }
      var messages = input.messages;
      if (config.userInput != null) {
        final user = config.userInput!.trim();
        if (user.isNotEmpty) {
          messages = [...messages, ChatMessage(role: ChatMessageRole.user, content: user)];
        }
      }
      generation = generations.start(
        // The frozen registry is part of request.injects. This private target
        // has no mutable registry entries that a later script call could add.
        targetTurnId: 'request:${lease.localId}',
        plan: input.plan,
        messages: messages,
        sampling: input.sampling,
        request: config.request,
        isCurrent: () => _scopeCurrent(lease),
        onAttempts: (_) {},
      );
      lease.hostId = generation.id;
      _checkLease(lease);
      final managed = generation;
      subscription = managed.signals.listen((signal) {
        if (!_scopeCurrent(lease) || lease.finished || lease.cancelled) {
          return;
        }
        if (signal.kind == ChatGenerationSignalKind.delta) {
          final event = signal.event;
          if (event is ChatTextDelta) {
            lease.text.write(event.text);
            hasText |= event.text.trim().isNotEmpty;
          }
        }
        final delivered = _notify(lease, signal.kind.name, <String, Object?>{
          'event': switch (signal.event) {
            ChatTextDelta(:final text) => <String, Object?>{'type': 'text', 'text': text},
            ChatReasoningDelta(:final text) => <String, Object?>{'type': 'reasoning', 'text': text},
            ChatCompleted(:final reason) => <String, Object?>{'type': 'completed', 'reason': reason.name},
            null => null,
          },
          'failure': signal.failure?.name,
          if (signal.kind == ChatGenerationSignalKind.ended) 'text': lease.text.toString(),
        });
        if (!delivered) {
          _cancelIfCurrent(lease);
          return;
        }
        if (signal.kind == ChatGenerationSignalKind.ended) {
          lease.finished = true;
        }
      }, onError: (Object _) {
        _cancelIfCurrent(lease);
      });
      final result = await managed.result;
      _checkLease(lease, allowFinished: true);
      final value = switch (result.kind) {
        ChatGenerationResultKind.completed => result.text ?? (hasText ? lease.text.toString() : null),
        ChatGenerationResultKind.failed => null,
        ChatGenerationResultKind.stopped => null,
      };
      lease.settle(value);
      return;
    } on ChatFailure catch (failure) {
      _settleFailure(lease, failure.kind);
      return;
    } catch (_) {
      if (lease.cancelled || !_scopeCurrent(lease)) {
        lease.settle(null);
        return;
      }
      _settleFailure(lease);
      return;
    } finally {
      _preparing.remove(lease);
      lease.flushLease?.cancel();
      if (generation != null) {
        generation.cancel();
      }
      if (subscription != null) {
        try {
          await subscription.cancel();
        } catch (_) {
          // The local lease/result is already settled. Cleanup must not make
          // the detached _run future report an unhandled transport error.
        }
      }
    }
  }

  void _settleFailure(
    _GenerationLease lease, [
    ChatFailureKind failure = ChatFailureKind.request,
  ]) {
    if (!_scopeCurrent(lease) || lease.cancelled) {
      lease.settle(null);
      return;
    }
    if (!lease.terminalNotified && !_notify(lease, 'failed', <String, Object?>{
        'event': null,
        'failure': failure.name,
      })) {
      _cancelLease(lease);
      return;
    }
    if (!_notify(lease, 'ended', {'text': lease.text.toString()})) {
      _cancelLease(lease);
      return;
    }
    lease.settle(null);
  }

  void _checkAvailable() {
    if (_disposed || !_scopeCurrent(null)) {
      throw const ChatFailure(ChatFailureKind.interrupted);
    }
  }

  void _checkLease(_GenerationLease lease, {bool allowFinished = false}) {
    if (!_scopeCurrent(lease) || lease.cancelled ||
        (lease.finished && !allowFinished)) {
      throw const ChatFailure(ChatFailureKind.interrupted);
    }
  }

  bool _scopeCurrent(_GenerationLease? lease) {
    if (_disposed || (lease != null && lease.cancelled)) {
      return false;
    }
    try {
      return host.isCurrent(scope);
    } catch (_) {
      return false;
    }
  }

  void _forgetActive(_GenerationLease lease) {
    if (identical(_operations[lease.localId], lease)) {
      _operations.remove(lease.localId);
    }
  }

  void _requireOwnedTurn(String targetTurnId) {
    if (targetTurnId != _injectionTarget) {
      throw const ChatFailure(ChatFailureKind.request);
    }
  }

  static _GenerationConfig _decodeConfig(
    Map<String, Object?> input, {
    required bool includeHistory,
  }) {
    _keys(input, const {'generation_id', 'user_input', 'should_stream',
      'should_silence', 'ordered_prompts', 'overrides', 'injects', 'custom_api'});
    if (input.containsKey('generation_id')) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    for (final key in const ['should_stream', 'should_silence']) {
      if (input.containsKey(key) && input[key] is! bool) {
        throw const ChatFailure(ChatFailureKind.request);
      }
    }
    String? userInput;
    if (input.containsKey('user_input')) {
      final value = input['user_input'];
      if (value is! String) {
        throw const ChatFailure(ChatFailureKind.request);
      }
      userInput = value;
      ChatGenerationPromptPlanner.contentBytes(value);
    }
    final request = const ChatGenerationRequestDto().decode(<String, Object?>{
      for (final key in const ['ordered_prompts', 'overrides', 'injects', 'custom_api'])
        if (input.containsKey(key)) key: input[key],
    });
    final ordered = request.orderedPrompts;
    final hasHistoryMarker = ordered?.any((prompt) => prompt.isHistory) ?? false;
    if (!includeHistory && hasHistoryMarker) {
      // Raw retains its original restricted contract. The host cannot resolve
      // plain chat history independently from assembled preset messages yet.
      throw const ChatFailure(ChatFailureKind.request);
    }
    if ((userInput?.trim().isNotEmpty ?? false) &&
        ordered != null && !hasHistoryMarker) {
      throw const ChatFailure(ChatFailureKind.request);
    }
    return _GenerationConfig(
      includeHistory: includeHistory && (ordered == null || hasHistoryMarker),
      userInput: userInput,
      request: request,
    );
  }

  static void _keys(Map<String, Object?> value, Set<String> expected) {
    if (!expected.containsAll(value.keys)) {
      throw const ChatFailure(ChatFailureKind.request);
    }
  }

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    for (final lease in _operations.values.toList()) {
      lease.disableListener();
      _cancelLease(lease);
    }
    _preparing.clear();
    _operations.clear();
    for (final id in _completedResults.keys.toList()) {
      _forgetCompletion(id);
    }
    generations.injections.clearTarget(_injectionTarget);
  }

  void _cancelIfCurrent(_GenerationLease lease) => _cancelLease(lease);

  void _cancelLease(_GenerationLease lease) {
    if (lease.completion.isCompleted || lease.cancelled) {
      return;
    }
    lease.cancelled = true;
    lease.flushLease?.cancel();
    // Revoke and settle before invoking cancellation or any external callback.
    final shouldNotify = _scopeCurrent(null);
    _forgetActive(lease);
    lease.settle(null);
    final hostId = lease.hostId;
    if (hostId != null) {
      generations.cancel(hostId);
    }
    if (!lease.endedNotified && shouldNotify) {
      if (!lease.terminalNotified) {
        _notify(lease, 'stopped', const {}, allowCancelled: true);
      }
      _notify(lease, 'ended', {'text': lease.text.toString()}, allowCancelled: true);
    }
  }

  bool _notify(_GenerationLease lease, String kind, Map<String, Object?> extra, {
    bool allowCancelled = false,
  }) {
    if (!_scopeCurrent(null) || (lease.cancelled && !allowCancelled) || lease.endedNotified) {
      return false;
    }
    if (kind == 'ended') {
      lease.endedNotified = true;
    }
    if (kind == 'completed' || kind == 'failed' || kind == 'stopped') {
      if (lease.terminalNotified) {
        return false;
      }
      lease.terminalNotified = true;
    }
    return lease.notify(kind, extra);
  }

  void _rememberCompletion(_GenerationLease lease, String? value) {
    _forgetActive(lease);
    if (!_scopeCurrent(null)) {
      return;
    }
    final now = DateTime.now();
    for (final entry in _completedResults.entries.toList()) {
      if (entry.value.expiresAt.isBefore(now)) {
        _forgetCompletion(entry.key);
      }
    }
    // UTF-16 storage bound as well as entry count/TTL; a large receipt cannot
    // fill the cache while every completed job still releases its active slot.
    final bytes = (value?.length ?? 0) * 2;
    if (bytes > _maxCompletedBytes) {
      return;
    }
    while (_completedResults.isNotEmpty &&
        (_completedResults.length >= _maxCompletedResults || _completedBytes + bytes > _maxCompletedBytes)) {
      _forgetCompletion(_completedResults.keys.first);
    }
    _completedResults[lease.localId] = _CompletedGeneration(
      value,
      now.add(_resultRetention),
      bytes,
      Timer(_resultRetention, () => _forgetCompletion(lease.localId)),
    );
    _completedBytes += bytes;
  }

  _CompletedGeneration? _forgetCompletion(String id) {
    final entry = _completedResults.remove(id);
    if (entry != null) {
      entry.timer.cancel();
      _completedBytes -= entry.bytes;
    }
    return entry;
  }
}

const _resultRetention = Duration(minutes: 2);
const _maxCompletedResults = ChatGenerationService.maxConcurrent * 4;
const _maxCompletedBytes = ChatManagedGeneration.maxOutputBytes * 4;

final class _CompletedGeneration {
  const _CompletedGeneration(this.value, this.expiresAt, this.bytes, this.timer);

  final String? value;
  final DateTime expiresAt;
  final int bytes;
  final Timer timer;
}

final class _GenerationConfig {
  const _GenerationConfig({
    required this.includeHistory,
    required this.userInput,
    required this.request,
  });

  final bool includeHistory;
  final String? userInput;
  final ChatGenerationRequest request;
}

final class _GenerationLease {
  _GenerationLease(this.listener);

  late String localId;
  void Function(Map<String, Object?> signal)? listener;
  int sequence = 0;
  String? hostId;
  KernelWriteLease? flushLease;
  bool finished = false;
  bool cancelled = false;
  bool endedNotified = false;
  bool terminalNotified = false;
  final StringBuffer text = StringBuffer();
  final Completer<String?> completion = Completer<String?>();
  void Function(_GenerationLease lease, String? value)? onSettled;

  bool notify(String kind, [Map<String, Object?> extra = const {}]) {
    final callback = listener;
    if (callback == null) {
      return true;
    }
    try {
      callback(Map.unmodifiable({
        'generation_id': localId,
        'sequence': sequence++,
        'kind': kind,
        ...extra,
      }));
      return true;
    } catch (_) {
      listener = null;
      return false;
    }
  }

  void disableListener() => listener = null;

  void settle(String? value) {
    finished = true;
    if (!completion.isCompleted) {
      completion.complete(value);
      onSettled?.call(this, value);
    }
  }
}
