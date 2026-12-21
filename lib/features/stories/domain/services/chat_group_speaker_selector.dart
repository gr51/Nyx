// 用可取消且有时限的小请求选择群聊发言者；失败、取消或非法输出不选择任何角色。
import 'dart:async';

import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';

import '../models/chat_generation_event.dart';
import '../models/chat_group.dart';
import '../models/chat_group_speaker_pick.dart';
import '../models/chat_message.dart';
import '../repositories/chat_generation_repository.dart';

final class ChatGroupSpeakerSelector {
  ChatGroupSpeakerSelector(this.repository);

  final ChatGenerationRepository repository;
  ChatGeneration? _generation;
  final _cancelled = Completer<void>();

  Future<ChatGroupMember?> select({
    required ModelConnection connection,
    required List<ChatGroupMember> candidates,
    required List<String> recentLines,
  }) async {
    if (_cancelled.isCompleted || candidates.isEmpty) return null;
    if (candidates.length == 1) return candidates.single;
    StreamSubscription<ChatGenerationEvent>? subscription;
    final result = Completer<ChatGroupMember?>();
    final output = StringBuffer();
    void finish(ChatGroupMember? member) {
      if (!result.isCompleted) result.complete(member);
    }

    try {
      final generation = repository.generate(
        connection: connection,
        messages: [
          ChatMessage(
            role: ChatMessageRole.system,
            content: ChatGroupSpeakerPick.instruction(candidates),
          ),
          ChatMessage(
            role: ChatMessageRole.user,
            content: ChatGroupSpeakerPick.transcript(recentLines),
          ),
        ],
        sampling: const SamplingParameters(maxTokens: 64, temperature: 0),
      );
      _generation = generation;
      subscription = generation.events.listen(
        (event) {
          switch (event) {
            case ChatTextDelta(:final text):
              if (output.length + text.length >
                  ChatGroupSpeakerPick.maxOutputLength) {
                finish(null);
              } else {
                output.write(text);
              }
            case ChatCompleted(:final reason):
              finish(
                reason == ChatFinishReason.stop
                    ? ChatGroupSpeakerPick.parse(output.toString(), candidates)
                    : null,
              );
            default:
              break;
          }
        },
        onError: (Object _) => finish(null),
        onDone: () => finish(null),
      );
      final picked = await Future.any<ChatGroupMember?>([
        result.future,
        _cancelled.future.then((_) => null),
      ]).timeout(const Duration(seconds: 15), onTimeout: () => null);
      return _cancelled.isCompleted ? null : picked;
    } catch (_) {
      return null;
    } finally {
      _cancelGeneration();
      await subscription?.cancel();
    }
  }

  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
    _cancelGeneration();
  }

  void _cancelGeneration() {
    final generation = _generation;
    _generation = null;
    generation?.cancel();
  }
}
