// 以只读消息切片驱动显示正则，独立处理正文行、规则宏上下文和临时推理。
import 'package:flutter/foundation.dart';
import 'package:nyx/domain/models/macro_context.dart';

import '../../domain/models/chat_resource_selection.dart';

import 'chat_display_text.dart';
import 'chat_message_stream_state.dart';

/// Riverpod 只发布显示正则真正依赖的值，不将整个聊天 ViewModel 交给消费者。
final class ChatDisplayProjectionState {
  ChatDisplayProjectionState({
    required this.messages,
    required List<String> ruleIds,
    required this.macros,
    required this.reasoning,
    this.selection,
  }) : ruleIds = List.unmodifiable(ruleIds);

  final ChatMessageStreamState messages;
  final List<String> ruleIds;
  final MacroContext? macros;
  final String? reasoning;
  final ChatResourceSelection? selection;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatDisplayProjectionState &&
          messages == other.messages &&
          listEquals(ruleIds, other.ruleIds) &&
          _sameMacros(macros, other.macros) &&
          reasoning == other.reasoning &&
          selection == other.selection;

  @override
  int get hashCode => Object.hash(
    messages,
    Object.hashAll(ruleIds),
    macros == null ? null : Object.hash(
      macros!.charName,
      macros!.userName,
      macros!.stableSeed,
      macros!.repeatable,
      macros!.now,
      macros!.random,
      Object.hashAllUnordered(macros!.values.entries.map(
        (entry) => Object.hash(entry.key, entry.value),
      )),
    ),
    reasoning,
    selection,
  );
}

/// 路由持有的显示消费者；其订阅和回收由路由的 ProviderSubscription 管理。
final class ChatDisplayProjection {
  ChatDisplayProjection(this._display);

  final ChatDisplayText _display;
  ChatMessageStreamState? _messages;
  List<ChatDisplayLine> _lines = const [];
  List<String> _ruleIds = const [];
  MacroContext? _macros;
  String? _reasoning;
  ChatResourceSelection? _selection;

  void show(ChatDisplayProjectionState state) {
    final messages = state.messages;
    final sessionId = messages.sessionId;
    final nextLines = messages == _messages
        ? _lines
        : sessionId == null
        ? const <ChatDisplayLine>[]
        : chatDisplayLines(
            sessionId: sessionId,
            opening: messages.opening,
            turns: messages.turns,
            entries: messages.entries,
          );
    _messages = messages;
    final changed = !listEquals(_lines, nextLines) ||
        !listEquals(_ruleIds, state.ruleIds) ||
        !_sameMacros(_macros, state.macros) ||
        _reasoning != state.reasoning ||
        _selection != state.selection;
    if (!changed) return;

    // ChatDisplayText 以列表身份校验异步重写；推理变化沿用同一份正文行。
    if (!listEquals(_lines, nextLines)) _lines = List.unmodifiable(nextLines);
    _ruleIds = state.ruleIds;
    _macros = state.macros;
    _reasoning = state.reasoning;
    _selection = state.selection;
    _display.show(
      _lines,
      ruleIds: _ruleIds,
      macros: () => state.macros!,
      reasoning: _reasoning,
      selection: _selection,
    );
  }
}

bool _sameMacros(MacroContext? a, MacroContext? b) =>
    identical(a, b) ||
    a != null &&
        b != null &&
        a.charName == b.charName &&
        a.userName == b.userName &&
        a.stableSeed == b.stableSeed &&
        a.repeatable == b.repeatable &&
        a.now == b.now &&
        identical(a.random, b.random) &&
        mapEquals(a.values, b.values);
