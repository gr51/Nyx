// 冻结发送前规则求值与提示贡献，仅在有效回复完成后提交会话独立的规则变量和去重状态。
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';
import 'package:nyx/features/rules/domain/models/rule_prompt_contribution.dart';
import 'package:nyx/features/rules/domain/services/rule_engine.dart';

import '../models/chat_session.dart';
import '../models/chat_turn.dart';
import '../variables/variable_address.dart';
import '../variables/variable_snapshot.dart';
import '../variables/variable_values.dart';
import 'chat_prompt_parts.dart';

final class ChatRuleEvaluation {
  ChatRuleEvaluation._(this.pack, this.before, this._overrides, this._onceIds);

  static const metadataKey = 'nyx_rule_state_v1';
  static const _engine = RuleEngine();

  final RulePack pack;
  final RuleExecutionResult before;
  final Map<String, Object?> _overrides;
  final Set<String> _onceIds;

  factory ChatRuleEvaluation.beforeSend({
    required RulePack pack,
    required ChatSession session,
    required VariableSnapshot snapshot,
    required String text,
    int swipeIndex = 0,
  }) {
    final stored = session.messageStream.chatMetadata[metadataKey];
    final state = stored is Map<String, Object?> ? stored : const <String, Object?>{};
    final rawVariables = state['variables'];
    final overrides = rawVariables is Map<String, Object?>
        ? VariableValues(rawVariables).entries : const <String, Object?>{};
    final rawOnce = state['onceIds'];
    final once = rawOnce is List<Object?>
        ? rawOnce.whereType<String>().take(4096).toSet() : <String>{};
    final context = <String, Object?>{
      ...?snapshot.values[VariableAddress.chat(session.id)]?.entries,
      ...overrides,
    };
    final frozenPack = pack.frozenCopy();
    final result = _engine.evaluate(
      pack: frozenPack,
      event: RuleTriggerEvent.beforeSend,
      context: RuleExecutionContext(
        variables: context, messageText: text, swipeIndex: swipeIndex,
        emittedOnceIds: once,
      ),
    );
    // 只保存规则改变的键，不能把 MVU 投影整体写回基础变量后再次重放。
    return ChatRuleEvaluation._(frozenPack, result,
      _changes(overrides, context, result.variables),
      {...once, ...result.newlyEmittedOnceIds});
  }

  VariableSnapshot promptSnapshot(VariableSnapshot original, String sessionId) =>
      VariableSnapshot.fromValues(revision: original.revision, values: {
        ...original.values,
        VariableAddress.chat(sessionId): VariableValues(before.variables),
      });

  String systemText(RulePromptPosition position) => before.promptContributions
      .where((item) => item.position == position)
      .map((item) => item.content).join('\n');

  List<DepthNote> get depthNotes => [
    for (final item in before.promptContributions)
      if (item.position == RulePromptPosition.atDepth)
        (depth: item.depth, order: item.order, role: PromptRole.system,
          text: item.content),
  ];

  /// 调用方须先确认 attempt 仍有效；这里无异步、无仓库写入或自动生成请求。
  void complete(ChatSession session, ChatTurn turn) {
    final context = <String, Object?>{
      ...session.projectedChatVariables(), ..._overrides,
    };
    final result = _engine.evaluate(
      pack: pack,
      event: RuleTriggerEvent.afterReply,
      context: RuleExecutionContext(
        variables: context, messageText: turn.assistantText,
        swipeIndex: turn.selectedReply, emittedOnceIds: _onceIds,
        eventPayload: {'turnId': turn.id},
      ),
    );
    final variables = VariableValues(
      _changes(_overrides, context, result.variables),
    ).entries;
    final once = {..._onceIds, ...result.newlyEmittedOnceIds}.toList()..sort();
    if (once.length > 4096) throw const FormatException('规则去重状态超出预算');
    if (variables.isEmpty && once.isEmpty) return;
    final stream = session.messageStream;
    session.replaceMessageStream(stream.copyWith(chatMetadata: {
      ...stream.chatMetadata,
      metadataKey: {'variables': variables, 'onceIds': once},
    }));
  }

  static Map<String, Object?> _changes(Map<String, Object?> previous,
      Map<String, Object?> input, Map<String, Object?> output) => {
    ...previous,
    for (final entry in output.entries)
      if (!input.containsKey(entry.key) || !_same(input[entry.key], entry.value))
        entry.key: entry.value,
  };

  static bool _same(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a is Map<String, Object?> && b is Map<String, Object?>) {
      return a.length == b.length && a.entries.every((entry) =>
        b.containsKey(entry.key) && _same(entry.value, b[entry.key]));
    }
    if (a is List<Object?> && b is List<Object?>) {
      return a.length == b.length && [for (var i = 0; i < a.length; i++) i]
        .every((i) => _same(a[i], b[i]));
    }
    return a == b;
  }
}
