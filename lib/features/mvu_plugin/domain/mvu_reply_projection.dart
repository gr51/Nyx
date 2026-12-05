// 把 MVU 的会话投影与指令块剥离适配成核心的回复变量投影挂载点。
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart';

import 'chat_mvu_state.dart';
import 'mvu_patch_engine.dart';

/// 单个会话的 MVU 投影：沿用重放缓存，不把派生变量写回基础变量。
final class MvuReplyProjector implements ReplyVariableProjector {
  final _state = ChatMvuState();

  @override
  Map<String, Object?> project({
    required Map<String, Object?> base,
    required List<ChatTurn> turns,
    int? endBefore,
  }) => _state.project(base: base, turns: turns, endBefore: endBefore);

  @override
  bool acceptsRelease({
    required Map<String, Object?> variables,
    required ChatTurn turn,
    required ReplyVariableReleaseRange range,
  }) => ChatMvuState.acceptsRelease(
    variables: variables,
    turn: turn,
    range: range,
  );
}

/// 剥离助手正文里的 MVU 指令块，供展示、摘要、翻译与提示词组装复用。
String stripMvuDirectives(String text) => MvuPatchEngine.stripMvuBlocks(text);
