// 校验角色卡文本生成请求，以原生文档租约和逐次确认约束真实生成。
import 'dart:async';

import 'package:nyx/core/platform/compatibility/compatibility_script_lease.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_request.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/services/chat_generation_prompt_planner.dart';
import '../view_models/chat_session_settings_token.dart';
import '../view_models/chat_view_model.dart';

enum ChatCardGenerationHostError { invalid, unavailable, busy, denied, revoked }

final class ChatCardGenerationHostFailure implements Exception {
  const ChatCardGenerationHostFailure(this.code);

  final ChatCardGenerationHostError code;

  @override
  String toString() => 'ChatCardGenerationHostFailure(${code.name})';
}

/// Exact immutable request for trusted UI. Preset mode uses the current
/// session's prompt assembly and may send chat history. Raw mode sends only
/// [rawMessages] in order. Routing always belongs to the application.
final class ChatCardGenerationRequest {
  const ChatCardGenerationRequest._({
    required this.frameId,
    required this.documentId,
    required this.sessionId,
    required this.sessionRevision,
    required this.generationId,
    required this.deadline,
    this.presetInput,
    this.rawMessages,
    this.injectedPrompts = const [],
  });

  final String frameId;
  final String documentId;
  final String sessionId;
  final int sessionRevision;
  final String? generationId;
  final DateTime deadline;
  final String? presetInput;
  final List<ChatMessage>? rawMessages;
  final List<ChatPromptInjection> injectedPrompts;
}

typedef ChatCardGenerationConfirm = FutureOr<bool> Function(
  ChatCardGenerationRequest request, {
  required bool Function() isCurrent,
  required Future<void> revoked,
});

/// One host per authorized surface activation. Pass a real native lease on
/// every call and [close] on teardown. The trusted confirmation callback must
/// present this exact proposal and dismiss its UI when `revoked` completes.
final class ChatCardGenerationHost {
  ChatCardGenerationHost({
    required ChatViewModel chat,
    required ChatCardGenerationConfirm confirm,
    required bool Function() isAuthorized,
  }) : _chat = chat,
       _confirm = confirm,
       _isAuthorized = isAuthorized,
       _session = chat.currentSession,
       _token = chat.captureSettings() {
    _chat.addListener(_checkPending);
  }

  static const _maxPending = 4;

  final ChatViewModel _chat;
  final ChatCardGenerationConfirm _confirm;
  final bool Function() _isAuthorized;
  final ChatSession? _session;
  final ChatSessionSettingsToken? _token;
  // At most one job per document; a JS generation ID never identifies work in
  // another document, even after a reload of the same frame.
  final _pending = <_Document, _GenerationJob>{};
  bool _closed = false;

  /// Dispatch the bridge's `generate.start`, `generate.raw` or
  /// `generate.cancel`. Start/raw return only the completed text. Keep this
  /// actual Future attached to native dispatch: native revocation can settle
  /// the RPC early while the confirmation still occupies work capacity.
  Future<Object> dispatch(
    String method,
    Map<String, Object?> params, {
    required CompatibilityScriptLease lease,
  }) async {
    final session = _session;
    final token = _token;
    if (session == null || token == null) {
      _fail(ChatCardGenerationHostError.unavailable);
    }
    final revision = session.revision;
    bool sourceCurrent() =>
        lease.isCurrent() && _scopeCurrent(revision) && lease.isCurrent();
    if (!sourceCurrent()) _fail(ChatCardGenerationHostError.revoked);
    final identity = lease.identity;
    final document = (
      epoch: identity.epoch,
      generation: identity.generation,
      frame: identity.frameId,
      nonce: identity.documentLeaseId,
    );

    if (method == 'generate.cancel') {
      _keys(params, const {'generation_id'});
      final id = _generationId(params['generation_id']);
      final job = _pending[document];
      if (!sourceCurrent()) _fail(ChatCardGenerationHostError.revoked);
      return job != null &&
          job.request.generationId == id &&
          job.requestId < identity.requestId &&
          job.isCurrent() &&
          job.revoke();
    }

    final raw = switch (method) {
      'generate.start' => false,
      'generate.raw' => true,
      _ => _fail(ChatCardGenerationHostError.unavailable),
    };
    if (_pending.length >= _maxPending || _pending.containsKey(document)) {
      _fail(ChatCardGenerationHostError.busy);
    }
    final (id, input, messages, injected) = _parse(params, raw: raw);
    final deadline = DateTime.now().add(lease.remainingTime);
    final request = ChatCardGenerationRequest._(
      frameId: identity.frameId,
      documentId: identity.documentLeaseId,
      sessionId: session.id,
      sessionRevision: revision,
      generationId: id,
      deadline: deadline,
      presetInput: input,
      rawMessages: messages,
      injectedPrompts: injected,
    );
    final job = _GenerationJob(request, lease, sourceCurrent);
    _pending[document] = job;
    try {
      job.check();
      final bool approved;
      try {
        approved = await _confirm(
          request,
          isCurrent: job.isCurrent,
          revoked: job.revoked,
        );
      } catch (_) {
        job.check();
        _fail(ChatCardGenerationHostError.unavailable);
      }
      job.check();
      if (!approved) _fail(ChatCardGenerationHostError.denied);

      final authorization = _chat.authorizeCardGeneration(
        token: token,
        expectedRevision: revision,
        deadline: deadline,
        input: input,
        rawMessages: messages,
        injectedPrompts: injected,
        isSourceCurrent: job.isCurrent,
        sourceRevoked: job.revoked,
      );
      job.authorization = authorization;
      job.check();
      if (authorization == null) _fail(ChatCardGenerationHostError.unavailable);
      final operation = _chat.startCardGeneration(authorization);
      if (operation == null) {
        job.check();
        _fail(ChatCardGenerationHostError.busy);
      }
      // The VM owns the save barrier, route acquisition and transport. It
      // keeps its work slot until an uncancellable route/save read settles.
      final text = await operation.result;
      job.check();
      return text;
    } finally {
      _pending.remove(document);
      job.finish();
    }
  }

  bool _scopeCurrent(int revision) {
    final token = _token;
    try {
      return !_closed &&
          _isAuthorized() &&
          !_closed &&
          token != null &&
          _chat.isSettingsCurrent(token) &&
          identical(_chat.currentSession, _session) &&
          _session?.revision == revision;
    } catch (_) {
      return false;
    }
  }

  void _checkPending() {
    for (final job in _pending.values.toList()) {
      if (!job.isCurrent()) job.revoke();
    }
  }

  /// Revoke pending confirmation and generation. Jobs stay charged until
  /// their actual dispatch Futures leave the adapter.
  void close() {
    if (_closed) return;
    _closed = true;
    _chat.removeListener(_checkPending);
    for (final job in _pending.values.toList()) {
      job.revoke();
    }
  }
}

typedef _Document = ({int epoch, int generation, String frame, String nonce});

final class _GenerationJob {
  _GenerationJob(this.request, CompatibilityScriptLease lease, this._source)
    : requestId = lease.identity.requestId {
    void Function()? notify = revoke;
    _detach = () => notify = null;
    unawaited(lease.ended.then<void>((_) => notify?.call()));
  }

  final int requestId;
  final ChatCardGenerationRequest request;
  final bool Function() _source;
  final _revoked = Completer<void>();
  late final void Function() _detach;
  bool _finished = false;
  ChatCardGenerationAuthorization? authorization;

  Future<void> get revoked => _revoked.future;

  bool isCurrent() =>
      !_finished &&
      !_revoked.isCompleted &&
      DateTime.now().isBefore(request.deadline) &&
      _source() &&
      !_revoked.isCompleted;

  void check() {
    if (isCurrent()) return;
    revoke();
    _fail(ChatCardGenerationHostError.revoked);
  }

  bool revoke() {
    if (_finished || _revoked.isCompleted) return false;
    _revoked.complete();
    _detach();
    authorization?.revoke();
    return true;
  }

  void finish() {
    _finished = true;
    _detach();
    authorization?.revoke();
    authorization = null;
  }
}

(String?, String?, List<ChatMessage>?, List<ChatPromptInjection>) _parse(
  Map<String, Object?> params, {
  required bool raw,
}) {
  _keys(params, const {'config', 'injectedPrompts'});
  final config = params['config'];
  if (config is! Map) _fail(ChatCardGenerationHostError.invalid);
  _keys(config, {
    'generation_id',
    'should_stream',
    if (raw) 'ordered_prompts' else 'user_input',
    'injects',
  });
  if (config.containsKey('should_stream') && config['should_stream'] != false) {
    _fail(ChatCardGenerationHostError.invalid);
  }
  final id = config.containsKey('generation_id')
      ? _generationId(config['generation_id'])
      : null;
  final injected = _parseInjections(
    params.containsKey('injectedPrompts')
        ? params['injectedPrompts']
        : config['injects'],
  );

  if (!raw) {
    final input = config.containsKey('user_input') ? config['user_input'] : '';
    if (input is! String) _fail(ChatCardGenerationHostError.invalid);
    ChatGenerationPromptPlanner.contentBytes(input);
    return (id, input, null, injected);
  }

  final prompts = config['ordered_prompts'];
  if (prompts is! List || prompts.isEmpty) {
    _fail(ChatCardGenerationHostError.invalid);
  }
  if (prompts.length > ChatGenerationPromptPlanner.maxItems) {
    throw const ChatFailure(ChatFailureKind.requestTooLarge);
  }
  final messages = <ChatMessage>[];
  var bytes = 0;
  for (final prompt in prompts) {
    if (prompt is! Map) _fail(ChatCardGenerationHostError.invalid);
    _keys(prompt, const {'role', 'content'});
    final role = switch (prompt['role']) {
      'system' => ChatMessageRole.system,
      'user' => ChatMessageRole.user,
      'assistant' => ChatMessageRole.assistant,
      _ => _fail(ChatCardGenerationHostError.invalid),
    };
    final content = prompt['content'];
    if (content is! String) _fail(ChatCardGenerationHostError.invalid);
    bytes += ChatGenerationPromptPlanner.contentBytes(content);
    if (bytes > ChatGenerationPromptPlanner.maxTotalBytes) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    messages.add(ChatMessage(role: role, content: content));
  }
  return (id, null, List.unmodifiable(messages), injected);
}

List<ChatPromptInjection> _parseInjections(Object? value) {
  if (value == null) return const [];
  if (value is! List) _fail(ChatCardGenerationHostError.invalid);
  if (value.length > ChatGenerationPromptPlanner.maxItems) {
    throw const ChatFailure(ChatFailureKind.requestTooLarge);
  }
  final result = <ChatPromptInjection>[];
  for (final entry in value) {
    if (entry is! Map) _fail(ChatCardGenerationHostError.invalid);
    _keys(entry, const {'id', 'role', 'content', 'position', 'depth', 'once'});
    final id = entry['id'];
    final role = switch (entry['role']) {
      'system' => ChatMessageRole.system,
      'user' => ChatMessageRole.user,
      'assistant' => ChatMessageRole.assistant,
      _ => _fail(ChatCardGenerationHostError.invalid),
    };
    final content = entry['content'];
    if (id is! String || content is! String) {
      _fail(ChatCardGenerationHostError.invalid);
    }
    final position = switch (entry['position']) {
      'in_chat' || 'at_depth' || null => ChatInjectionPosition.atDepth,
      'none' => ChatInjectionPosition.before,
      'before' => ChatInjectionPosition.before,
      'after' => ChatInjectionPosition.after,
      _ => _fail(ChatCardGenerationHostError.invalid),
    };
    final depth = entry['depth'] ?? 0;
    final once = entry['once'] ?? false;
    if (depth is! int || once is! bool) {
      _fail(ChatCardGenerationHostError.invalid);
    }
    final injection = ChatPromptInjection(
      id: id,
      role: role,
      content: content,
      position: position,
      depth: depth,
      once: once,
    );
    ChatGenerationPromptPlanner.validateInjection(injection);
    result.add(injection);
  }
  return List.unmodifiable(result);
}

String _generationId(Object? value) {
  if (value is! String ||
      value.isEmpty ||
      value.length > ChatGenerationPromptPlanner.maxIdLength ||
      value.contains('\u0000')) {
    _fail(ChatCardGenerationHostError.invalid);
  }
  return value;
}

void _keys(Map<Object?, Object?> value, Set<String> allowed) {
  if (value.length > allowed.length ||
      value.keys.any((key) => !allowed.contains(key))) {
    _fail(ChatCardGenerationHostError.invalid);
  }
}

Never _fail(ChatCardGenerationHostError error) =>
    throw ChatCardGenerationHostFailure(error);
