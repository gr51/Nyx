// 执行已获宿主授权的插件与角色卡生成，复用保存屏障和可取消的生成服务。
import 'dart:async';

import 'package:nyx/features/tavern_kernel/data/services/kernel_generation_adapter.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_generation_dispatcher.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_generation_host.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_host_bridge.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_event.dart';
import '../../domain/models/chat_generation_request.dart';
import '../../domain/models/chat_generation_signal.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/services/chat_generation_service.dart';

final class ChatPluginGenerationOperation {
  const ChatPluginGenerationOperation({required this.result, required this.cancel});

  final Future<String> result;
  final void Function() cancel;
}

/// Owner-only adapter. It has no plugin grant, kernel dispatcher or RPC entry.
final class ChatCardGeneration {
  ChatCardGeneration({
    required ChatGenerationRepository repository,
    required this.revision,
    required this.isAuthorized,
    required this.flush,
    required this.prepare,
    required this.rawMessages,
  }) : _service = ChatGenerationService(repository);

  final int revision;
  final bool Function() isAuthorized;
  final Future<bool> Function() flush;
  final Future<KernelGenerationInput> Function() prepare;
  final List<ChatMessage>? rawMessages;
  final ChatGenerationService _service;
  final _cancellation = Completer<void>();

  bool get isCancelled => _cancellation.isCompleted;
  bool get isCurrent => !isCancelled && isAuthorized();
  Future<void> get cancelled => _cancellation.future;

  void _requireCurrent() {
    if (!isCurrent) throw const ChatFailure(ChatFailureKind.interrupted);
  }

  Future<String> run() async {
    try {
      _requireCurrent();
      if (!await flush()) throw const ChatFailure(ChatFailureKind.interrupted);
      _requireCurrent();
      final input = await prepare();
      _requireCurrent();
      final raw = rawMessages;
      if (input.revision != revision ||
          (raw != null && input.messages.isNotEmpty)) {
        throw const ChatFailure(ChatFailureKind.interrupted);
      }
      final generation = _service.start(
        // 此服务实例仅属于本操作，无法访问任何已注册的会话或插件注入。
        targetTurnId: 'card-completion',
        plan: input.plan,
        messages: input.messages,
        sampling: input.sampling,
        request: raw == null
            ? null
            : ChatGenerationRequest(
                orderedPrompts: [
                  for (final (index, message) in raw.indexed)
                    ChatOrderedPrompt(
                      id: 'raw-$index',
                      role: message.role,
                      content: message.content,
                    ),
                ],
              ),
        isCurrent: () => isCurrent,
        onAttempts: (_) {},
      );
      // 仅以完成结果对外返回文本；服务仍负责传输、预算和取消。
      generation.signals.listen(null);
      final result = await generation.result;
      _requireCurrent();
      return switch (result) {
        ChatGenerationResult(
          kind: ChatGenerationResultKind.completed,
          reason: ChatFinishReason.stop,
          text: final String text,
        ) => text,
        ChatGenerationResult(reason: ChatFinishReason.length) =>
          throw const ChatFailure(ChatFailureKind.length),
        ChatGenerationResult(reason: ChatFinishReason.contentFilter) =>
          throw const ChatFailure(ChatFailureKind.contentFilter),
        ChatGenerationResult(kind: ChatGenerationResultKind.failed) =>
          throw ChatFailure(result.failure ?? ChatFailureKind.request),
        _ => throw const ChatFailure(ChatFailureKind.interrupted),
      };
    } on ChatFailure {
      rethrow;
    } catch (_) {
      throw ChatFailure(
        isCurrent ? ChatFailureKind.request : ChatFailureKind.interrupted,
      );
    } finally {
      _service.dispose();
    }
  }

  void cancel() {
    if (_cancellation.isCompleted) return;
    _cancellation.complete();
    _service.dispose();
  }
}

final class ChatPluginGeneration implements KernelGenerationHost {
  ChatPluginGeneration({
    required this.scope,
    required this.revision,
    required ChatGenerationRepository repository,
    required this._current,
    required this._flush,
    required this.prepare,
  }) : _service = ChatGenerationService(repository);

  final KernelGenerationScope scope;
  final int revision;
  final bool Function() _current;
  final Future<bool> Function() _flush;
  final Future<KernelGenerationInput> Function(bool includeHistory) prepare;
  final ChatGenerationService _service;
  late final _adapter = KernelGenerationAdapter(
    dispatcher: KernelGenerationDispatcher(
      scope: scope,
      host: this,
      generations: _service,
      flush: _flushRevision,
    ),
  );
  bool _cancelled = false;

  @override
  bool isCurrent(KernelGenerationScope scope) =>
      identical(scope, this.scope) && !_cancelled && _current();

  void _requireCurrent(KernelWriteLease lease) {
    if (!lease.isCurrent || !isCurrent(scope)) {
      throw const ChatFailure(ChatFailureKind.interrupted);
    }
  }

  Future<int> _flushRevision(KernelWriteLease lease) async {
    _requireCurrent(lease);
    if (!await _flush()) throw const ChatFailure(ChatFailureKind.interrupted);
    _requireCurrent(lease);
    return revision;
  }

  @override
  Future<KernelGenerationInput?> resolveGeneration({
    required KernelGenerationScope scope,
    required int revision,
    required bool includeHistory,
    required KernelWriteLease lease,
  }) async {
    if (!identical(scope, this.scope) || revision != this.revision) return null;
    _requireCurrent(lease);
    final input = await prepare(includeHistory);
    _requireCurrent(lease);
    return input;
  }

  Future<String> run({
    List<ChatMessage>? rawMessages,
    void Function(String)? onDelta,
  }) async {
    ChatFailureKind? failure;
    try {
      final id = await _adapter.invoke(
        rawMessages == null ? 'tavern.generation.start' : 'tavern.generation.startRaw',
        {
          'config': <String, Object?>{
            if (rawMessages != null)
              'ordered_prompts': [
                for (final message in rawMessages)
                  <String, Object?>{
                    'role': message.role.name,
                    'content': message.content,
                  },
              ],
          },
        },
        onEvent: (signal) {
          final event = signal['event'];
          switch (signal['kind']) {
            case 'delta':
              if (event is Map && event['type'] == 'text' && event['text'] is String) {
                onDelta?.call(event['text'] as String);
              }
            case 'completed':
              if (event is Map) {
                failure = switch (event['reason']) {
                  'length' => ChatFailureKind.length,
                  'contentFilter' => ChatFailureKind.contentFilter,
                  _ => null,
                };
              }
            case 'failed':
              failure = ChatFailureKind.values
                      .where((kind) => kind.name == signal['failure'])
                      .firstOrNull ??
                  ChatFailureKind.request;
          }
        },
      ) as String;
      final text = await _adapter.invoke('tavern.generation.result', {
        'generationId': id,
      });
      if (!isCurrent(scope)) throw const ChatFailure(ChatFailureKind.interrupted);
      if (failure case final kind?) throw ChatFailure(kind);
      if (text is! String) throw const ChatFailure(ChatFailureKind.interrupted);
      return text;
    } finally {
      cancel();
    }
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _adapter.dispose();
    _service.dispose();
  }
}
