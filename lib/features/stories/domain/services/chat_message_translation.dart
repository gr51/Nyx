// 冻结所选消息原文，经会话模型路由与生成门面发起可取消的翻译请求，并计算译文插入位置。
import 'dart:math' as math;

import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/domain/services/text_token_counter.dart';
import 'package:nyx/features/stories/domain/services/chat_token_counter.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration_failure.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/models/model_usage_purpose.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/translate/domain/models/translation_language.dart';
import 'package:nyx/features/translate/domain/models/translation_marker.dart';
import 'package:nyx/features/translate/domain/services/translation_prompt.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';

import '../models/chat_failure.dart';
import '../models/chat_generation_event.dart';
import '../models/chat_generation_signal.dart';
import '../models/chat_message.dart';
import '../models/chat_message_part.dart';
import '../models/chat_message_stream.dart';
import '../models/chat_routing.dart';
import '../models/chat_session.dart';
import '../repositories/chat_generation_repository.dart';
import 'reply_variable_projection.dart';
import 'chat_generation_prompt_planner.dart';
import 'chat_generation_service.dart';
import 'chat_request_byte_estimator.dart';
import 'chat_route_allocation.dart';
import 'chat_usage_purpose.dart';
import 'chat_worldbook_tokenizer_provider.dart';

final class ChatMessageTranslation {
  ChatMessageTranslation._({
    required this.language,
    required this.recordIds,
    required this._sources,
    required this._target,
    required this._cursors,
  });

  /// 按会话存储顺序冻结可见、非空的所选消息；没有可翻译内容时返回 null。
  static ChatMessageTranslation? prepare(
    ChatSession session,
    Iterable<String> recordIds,
    TranslationLanguage language,
  ) {
    final wanted = recordIds.toSet();
    final stream = session.messageStream;
    final ids = <String>[];
    final sources = <String>[];
    for (final record in stream.messages) {
      if (!wanted.contains(record.id) || record.hidden) continue;
      final text = record.id == stream.openingMessageId
          ? session.openingText
          : record.role == ChatMessageRole.assistant
          ? ReplyVariableProjection.stripDirectives(
              record.mes,
              sessionId: session.id,
            )
          : record.mes;
      if (text.trim().isEmpty) continue;
      ids.add(record.id);
      sources.add(text);
    }
    if (sources.isEmpty) return null;
    return ChatMessageTranslation._(
      language: language,
      recordIds: List.unmodifiable(ids),
      sources: List.unmodifiable(sources),
      target: session.modelTarget,
      cursors: session.routingCursors,
    );
  }

  final TranslationLanguage language;

  /// 实际参与翻译的消息 ID，按存储顺序排列。
  final List<String> recordIds;
  final List<String> _sources;
  final ModelTarget? _target;
  final List<ChatRoutingCursor> _cursors;
  ChatManagedGeneration? _generation;
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _generation?.cancel();
  }

  /// 返回已加“〔译〕”标记的译文；取消或失去当前会话时返回 null。
  /// 请求在 [UsagePurpose.translation] 用途下发出，用量账本据此归类。
  Future<String?> generate({
    required ModelConnectionRepository connections,
    required ChatGenerationRepository generation,
    required bool Function() isCurrent,
    int? maxRequestBytes,
    ChatWorldbookTokenizerProvider tokenizerProvider =
        const UnsupportedChatWorldbookTokenizerProvider(),
    void Function(String text)? onProgress,
  }) => runWithUsagePurpose(
    UsagePurpose.translation,
    () => _generate(
      connections: connections,
      generation: generation,
      isCurrent: isCurrent,
      maxRequestBytes: maxRequestBytes,
      tokenizerProvider: tokenizerProvider,
      onProgress: onProgress,
    ),
  );

  Future<String?> _generate({
    required ModelConnectionRepository connections,
    required ChatGenerationRepository generation,
    required bool Function() isCurrent,
    required int? maxRequestBytes,
    required ChatWorldbookTokenizerProvider tokenizerProvider,
    required void Function(String text)? onProgress,
  }) async {
    bool current() => !_cancelled && isCurrent();
    if (!current()) return null;
    try {
      final configuration = await connections.loadConfiguration();
      if (!current()) return null;
      final allocation = ChatRouteAllocation.prepare(
        configuration: configuration.select(_resolveTarget(configuration)),
        cursors: _cursors,
        tokenizerProvider: tokenizerProvider,
      );
      if (allocation == null) {
        throw const ChatFailure(ChatFailureKind.notConfigured);
      }
      final prompt = TranslationPrompt.build(language, _sources);
      final messages = [
        ChatMessage(role: ChatMessageRole.system, content: prompt.system),
        ChatMessage(role: ChatMessageRole.user, content: prompt.user),
      ];
      final byteLimit = math.min(
        maxRequestBytes ?? ChatGenerationPromptPlanner.maxAssembledBytes,
        ChatGenerationPromptPlanner.maxAssembledBytes,
      );
      if (estimateChatRequestBytes(messages) > byteLimit) {
        throw const ChatFailure(ChatFailureKind.requestTooLarge);
      }
      final counter = chatTokenCounter(
        allocation.plan.candidates.first.worldbookTokenizer,
      );
      final replyTokens = _replyTokens(
        promptTokens: countRequestTokens(
          messages.map((message) => message.content),
          counter: counter,
        ).total.value,
        sourceTokens: _sources.fold(
          0,
          (sum, text) => sum + counter.count(text).value,
        ),
        contextTokens:
            allocation.plan.candidates.first.connection.contextTokens ??
            configuration.contextTokens,
      );
      final service = ChatGenerationService(generation);
      try {
        final operation = service.start(
          targetTurnId: 'message-translation',
          plan: allocation.plan,
          messages: messages,
          sampling: SamplingParameters(maxTokens: replyTokens),
          isCurrent: current,
          onAttempts: (_) {},
        );
        _generation = operation;
        final progress = StringBuffer();
        await for (final signal in operation.signals) {
          if (signal.event case ChatTextDelta(:final text)) {
            progress.write(text);
            if (current()) onProgress?.call(progress.toString());
          }
        }
        final result = await operation.result;
        if (!current()) return null;
        return TranslationMarker.mark(_completedText(result));
      } finally {
        _generation = null;
        service.dispose();
      }
    } on ModelConfigurationFailure catch (failure) {
      if (!current()) return null;
      throw ChatFailure(switch (failure.kind) {
        ModelConfigurationFailureKind.referenced ||
        ModelConfigurationFailureKind.invalid => ChatFailureKind.notConfigured,
        _ => ChatFailureKind.connectionLoad,
      });
    } catch (_) {
      if (!current()) return null;
      rethrow;
    }
  }

  /// 模型设置为翻译单独指定的连接优先，其次是会话模型，最后是当前目标。
  ModelTarget? _resolveTarget(ModelConfiguration configuration) {
    final assigned = configuration.purposeTargets[ModelUsagePurpose.translate];
    if (assigned != null && configuration.contains(assigned)) return assigned;
    return _target ?? configuration.currentTarget;
  }

  /// 译文长度与原文相当；预留两倍原文估算并受上下文窗口约束。
  static int _replyTokens({
    required int promptTokens,
    required int sourceTokens,
    required int? contextTokens,
  }) {
    var reply = math.min(
      SamplingParameters.maxTokensLimit,
      math.max(1024, sourceTokens * 2 + 256),
    );
    if (contextTokens != null) {
      final room = contextTokens - promptTokens;
      if (room < math.max(64, sourceTokens)) {
        throw const ChatFailure(ChatFailureKind.requestTooLarge);
      }
      reply = math.min(reply, room);
    }
    return reply;
  }

  static String _completedText(ChatGenerationResult result) {
    if (result.kind != ChatGenerationResultKind.completed) {
      throw ChatFailure(result.failure ?? ChatFailureKind.interrupted);
    }
    switch (result.reason) {
      case ChatFinishReason.length:
        throw const ChatFailure(ChatFailureKind.length);
      case ChatFinishReason.contentFilter:
        throw const ChatFailure(ChatFailureKind.contentFilter);
      case ChatFinishReason.stop:
        break;
      case null:
        throw const ChatFailure(ChatFailureKind.interrupted);
    }
    final text = result.text?.trim() ?? '';
    if (text.isEmpty) throw const ChatFailure(ChatFailureKind.emptyResponse);
    if (TranslationMarker.mark(text).length > ChatMessageLimits.assistant) {
      throw const ChatFailure(ChatFailureKind.responseTooLarge);
    }
    return text;
  }

  /// 译文插在所选消息中最靠后一条之后；属于回合的消息越过该回合的回复，
  /// 不拆开用户消息与回复。所选消息都已不在流中时返回 null。
  static int? insertionIndex(ChatMessageStream stream, Iterable<String> ids) {
    final wanted = ids.toSet();
    var last = -1;
    for (final link in stream.turnLinks) {
      if (wanted.contains(link.userMessageId) ||
          wanted.contains(link.assistantMessageId)) {
        last = math.max(last, stream.indexOfId(link.assistantMessageId));
      }
    }
    for (final id in wanted) {
      last = math.max(last, stream.indexOfId(id));
    }
    return last < 0 ? null : last + 1;
  }
}
