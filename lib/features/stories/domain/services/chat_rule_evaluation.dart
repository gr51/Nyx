// 冻结规则提示并按选中回复路径保存变量结算、完成事件及去重状态。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';
import 'package:nyx/features/rules/domain/models/rule_prompt_contribution.dart';
import 'package:nyx/features/rules/domain/services/rule_engine.dart';

import '../models/chat_session.dart';
import '../models/chat_message_record.dart';
import '../models/chat_message_visibility.dart';
import '../models/chat_turn.dart';
import '../variables/variable_address.dart';
import '../variables/variable_snapshot.dart';
import '../variables/variable_values.dart';
import 'chat_prompt_parts.dart';

final class ChatRuleEvaluation {
  ChatRuleEvaluation._(
    this.pack, this.before, this._overrides, this._onceIds, this._sources,
    this._tailTurnId, this._parentState, this._text, this._swipeIndex,
  );

  static const metadataKey = 'nyx_rule_state_v1';
  static const _engine = RuleEngine();

  final RulePack pack;
  final RuleExecutionResult before;
  final Map<String, Object?> _overrides;
  final Set<String> _onceIds;
  final Map<String, Object?> _sources;
  final String? _tailTurnId;
  final Map<String, Object?> _parentState;
  final String _text;
  final int _swipeIndex;

  factory ChatRuleEvaluation.beforeSend({
    required RulePack pack,
    required ChatSession session,
    required VariableSnapshot snapshot,
    required String text,
    int swipeIndex = 0,
  }) {
    final state = _selectedState(session);
    final sources = snapshot.values[VariableAddress.chat(session.id)]?.entries
        ?? const <String, Object?>{};
    final overrides = _applicableOverrides(state, sources);
    final once = _readOnce(state);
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
      {...once, ...result.newlyEmittedOnceIds}, sources,
      session.turns.lastOrNull?.id,
      _selectedState(session, endBefore: session.turns.length - 1),
      text, swipeIndex);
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
  /// 成功完成回复推进一个回合，临时 Buff 默认在此到期；显式 payload 可覆盖到期信号。
  void complete(ChatSession session, ChatTurn turn, {
    Map<String, Object?> eventPayload = const {},
  }) {
    if (turn.status != ChatTurnStatus.complete ||
        turn.assistantVisibility == ChatMessageVisibility.deleted) {
      return;
    }
    final stream = session.messageStream;
    final turnIndex = session.turns.indexWhere((item) => item.id == turn.id);
    if (turnIndex < 0) return;
    final current = session.turns[turnIndex];
    if (current.selectedReply != turn.selectedReply ||
        current.assistantText != turn.assistantText ||
        current.status != ChatTurnStatus.complete) {
      return;
    }
    final link = stream.turnLinks[turnIndex];
    final message = stream.messageAt(stream.indexOfId(link.assistantMessageId))!;
    final path = _pathThrough(session, turnIndex);
    final existing = _asMap(message.selectedInfo[metadataKey]);
    // 同一候选的完成回调即使换了求值器实例也不能再次结算。
    if (existing['path'] == path) return;

    var acceptedOverrides = _overrides;
    var acceptedOnce = _onceIds;
    // 真实重生成在追加候选前装配提示；完成时必须回到目标轮的父状态结算。
    if (_tailTurnId == turn.id) {
      final parentOverrides = _applicableOverrides(_parentState, _sources);
      final parentOnce = _readOnce(_parentState);
      final input = {..._sources, ...parentOverrides};
      final before = _engine.evaluate(
        pack: pack, event: RuleTriggerEvent.beforeSend,
        context: RuleExecutionContext(
          variables: input, messageText: _text, swipeIndex: _swipeIndex,
          emittedOnceIds: parentOnce,
        ),
      );
      acceptedOverrides = _changes(parentOverrides, input, before.variables);
      acceptedOnce = {...parentOnce, ...before.newlyEmittedOnceIds};
    }
    final sources = session.projectedChatVariables();
    // 新回复的 MVU 写入优先于发送前的旧覆盖，避免旧钳位遮住本轮更新。
    final overrides = _applicableOverrides({
      'variables': acceptedOverrides, 'sources': _sources,
    }, sources);
    final context = <String, Object?>{
      ...sources, ...overrides,
    };
    final result = _engine.evaluate(
      pack: pack,
      event: RuleTriggerEvent.afterReply,
      context: RuleExecutionContext(
        variables: context, messageText: turn.assistantText,
        swipeIndex: turn.selectedReply, emittedOnceIds: acceptedOnce,
        eventPayload: {
          'turnCompleted': true,
          'expireTemporaryBuffs': true,
          ...eventPayload,
          'turnId': turn.id,
          'messageId': message.id,
          'swipeIndex': turn.selectedReply,
        },
      ),
    );
    final variables = VariableValues(
      _changes(overrides, context, result.variables),
    ).entries;
    final once = {...acceptedOnce, ...result.newlyEmittedOnceIds}.toList()..sort();
    if (once.length > 4096) throw const FormatException('规则去重状态超出预算');
    final branch = <String, Object?>{
      'path': path,
      'variables': variables,
      'sources': {
        for (final key in variables.keys)
          if (sources.containsKey(key)) key: sources[key],
      },
      'onceIds': once,
    };
    final updated = ChatMessageRecord(
      id: message.id, role: message.role, name: message.name,
      hidden: message.hidden, mes: message.mes, createdAt: message.createdAt,
      swipes: message.swipes, swipeId: message.swipeId,
      variables: message.variables, extra: message.extra,
      swipeInfo: [
        for (final (index, info) in message.swipeInfo.indexed)
          if (index == turn.selectedReply) {...info, metadataKey: branch}
          else info,
      ],
    );
    final oldState = _asMap(stream.chatMetadata[metadataKey]);
    session.replaceMessageStream(stream.copyWith(
      messages: [for (final item in stream.messages)
        if (item.id == updated.id) updated else item],
      chatMetadata: {
        ...stream.chatMetadata,
        // 保留旧调用者读取的字段；新求值以候选记录为准。
        metadataKey: {
          ...oldState,
          'variables': variables, 'onceIds': once,
          'branchVersion': 1,
          'legacy': oldState['branchVersion'] == 1
              ? _asMap(oldState['legacy']) : oldState,
        },
      },
    ));
  }

  static Map<String, Object?> _asMap(Object? value) =>
      value is Map<String, Object?> ? value : const {};

  static Set<String> _readOnce(Map<String, Object?> state) {
    final raw = state['onceIds'];
    return raw is List<Object?>
        ? raw.whereType<String>().take(4096).toSet() : <String>{};
  }

  static Map<String, Object?> _applicableOverrides(
    Map<String, Object?> state, Map<String, Object?> sources,
  ) {
    final variables = VariableValues(_asMap(state['variables'])).entries;
    if (!state.containsKey('sources')) return variables;
    final previous = _asMap(state['sources']);
    return {
      for (final entry in variables.entries)
        if (previous.containsKey(entry.key) == sources.containsKey(entry.key) &&
            _same(previous[entry.key], sources[entry.key]))
          entry.key: entry.value,
    };
  }

  static Map<String, Object?> _selectedState(ChatSession session, {int? endBefore}) {
    final stream = session.messageStream;
    final root = _asMap(stream.chatMetadata[metadataKey]);
    if (root['branchVersion'] != 1) return root;
    var state = _asMap(root['legacy']);
    var path = '';
    for (final (index, turn) in session.turns.indexed) {
      if (endBefore != null && index >= endBefore) break;
      path = _nextPath(path, turn);
      if (turn.assistantVisibility == ChatMessageVisibility.deleted) continue;
      final link = stream.turnLinks[index];
      final message = stream.messageAt(stream.indexOfId(link.assistantMessageId))!;
      final candidate = _asMap(message.selectedInfo[metadataKey]);
      // 较早轮切换候选后，不继承基于另一条历史路径结算的后续覆盖。
      if (candidate['path'] == path) state = candidate;
    }
    return state;
  }

  static String _pathThrough(ChatSession session, int end) {
    var path = '';
    for (var index = 0; index <= end; index++) {
      path = _nextPath(path, session.turns[index]);
    }
    return path;
  }

  static String _nextPath(String parent, ChatTurn turn) => sha256.convert(
    utf8.encode(jsonEncode([
      parent, turn.id, turn.selectedReply, turn.assistantText,
      turn.assistantVisibility.name,
      [for (final range in turn.replies[turn.selectedReply].mvuRanges)
        [range.start, range.end]],
    ])),
  ).toString();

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
