// 协调单次辅助生成的保存屏障、授权检查、冻结输入、增量通知和取消生命周期。
import 'dart:async';

import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';

import '../domain/models/chat_auxiliary_generation_input.dart';
import '../domain/models/chat_failure.dart';
import '../domain/models/chat_generation_event.dart';
import '../domain/models/chat_generation_request.dart';
import '../domain/models/chat_generation_signal.dart';
import '../domain/models/chat_message.dart';
import '../domain/repositories/chat_generation_repository.dart';
import '../domain/services/chat_generation_prompt_planner.dart';
import '../domain/services/chat_generation_service.dart';
import '../domain/services/chat_usage_purpose.dart';

/// 只接受会话 owner 提供的类型化输入和授权回调，不持有会话或可调用的 RPC。
final class ChatAuxiliaryGeneration {
  ChatAuxiliaryGeneration({
    required ChatGenerationRepository repository,
    required this.revision,
    required this.isAuthorized,
    required this.flush,
    required this.prepare,
    List<ChatMessage>? rawMessages,
    List<ChatPromptInjection> injects = const [],
  }) : rawMessages = rawMessages == null
           ? null
           : List.unmodifiable(rawMessages),
       injects = List.unmodifiable(injects),
       _service = ChatGenerationService(repository) {
    for (final injection in this.injects) {
      ChatGenerationPromptPlanner.validateInjection(injection);
    }
  }

  final int revision;
  final bool Function() isAuthorized;
  final Future<bool> Function() flush;
  final Future<ChatAuxiliaryGenerationInput> Function() prepare;
  final List<ChatMessage>? rawMessages;
  final List<ChatPromptInjection> injects;
  final ChatGenerationService _service;
  final _cancellation = Completer<void>();
  bool _started = false;

  bool get isCancelled => _cancellation.isCompleted;
  bool get isCurrent {
    if (isCancelled) return false;
    try {
      return isAuthorized();
    } catch (_) {
      return false;
    }
  }

  static List<ChatMessage> freezeRawMessages(List<ChatMessage> messages) {
    if (messages.isEmpty) throw const ChatFailure(ChatFailureKind.request);
    if (messages.length > ChatGenerationPromptPlanner.maxItems) {
      throw const ChatFailure(ChatFailureKind.requestTooLarge);
    }
    final frozen = List<ChatMessage>.unmodifiable(messages);
    var bytes = 0;
    for (final message in frozen) {
      bytes += ChatGenerationPromptPlanner.contentBytes(message.content);
      if (bytes > ChatGenerationPromptPlanner.maxTotalBytes) {
        throw const ChatFailure(ChatFailureKind.requestTooLarge);
      }
    }
    return frozen;
  }

  /// 撤销时立即结算调用方结果，实际准备仍由会话 owner 追踪。
  Future<String> settle(Future<String> work) => Future.any([
    work,
    _cancellation.future.then<String>(
      (_) => throw const ChatFailure(ChatFailureKind.interrupted),
    ),
  ]);

  void _requireCurrent() {
    if (!isCurrent) throw const ChatFailure(ChatFailureKind.interrupted);
  }

  /// 保留实际准备 Future，owner 可在撤销时提前结算 UI 并继续追踪在途读取。
  /// 请求在 [UsagePurpose.plugin] 用途下发出，用量账本据此归类。
  Future<String> run({void Function(String)? onDelta}) =>
      runWithUsagePurpose(UsagePurpose.plugin, () => _run(onDelta: onDelta));

  Future<String> _run({void Function(String)? onDelta}) async {
    if (_started) throw const ChatFailure(ChatFailureKind.interrupted);
    _started = true;
    StreamSubscription<ChatGenerationSignal>? subscription;
    var callbackFailed = false;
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
      final assembled = raw == null && injects.isNotEmpty
          ? const ChatGenerationPromptPlanner().assemble(
              messages: input.messages,
              request: ChatGenerationRequest(injects: injects),
              trustedHistory: true,
            )
          : input.messages;
      final generation = _service.start(
        targetTurnId: 'auxiliary-completion',
        plan: input.plan,
        messages: assembled,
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
                injects: injects,
              ),
        isCurrent: () => isCurrent,
        onAttempts: (_) {},
      );
      subscription = generation.signals.listen((signal) {
        if (!isCurrent || signal.kind != ChatGenerationSignalKind.delta) return;
        if (signal.event case ChatTextDelta(:final text)) {
          try {
            onDelta?.call(text);
          } catch (_) {
            callbackFailed = true;
            _service.dispose();
          }
        }
      });
      final result = await generation.result;
      _requireCurrent();
      if (callbackFailed) throw const ChatFailure(ChatFailureKind.interrupted);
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
      await subscription?.cancel();
    }
  }

  void cancel() {
    if (_cancellation.isCompleted) return;
    _cancellation.complete();
    _service.dispose();
  }
}
