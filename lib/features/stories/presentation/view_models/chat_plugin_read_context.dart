// 为已授权插件投影当前会话可读正文，按原生通道的大小限制保留最近消息。
import 'dart:convert';

import 'package:nyx/core/platform/local_plugin_runtime.dart'
    show localPluginMaxContextUnits;

import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/services/reply_variable_projection.dart';

const _maxText = 2000;
const _maxTurns = 20;

String pluginUserText(ChatTurn turn) =>
    turn.userVisibility.includedInHistory ? _clip(turn.userText) : '';

String pluginAssistantText(ChatTurn turn, {String? sessionId}) =>
    turn.assistantVisibility.includedInHistory
    ? _clip(
        ReplyVariableProjection.stripDirectives(
          turn.assistantText,
          sessionId: sessionId,
        ),
      )
    : '';

Map<String, Object?> buildPluginChatContext(
  ChatSessionSnapshot session, {
  required bool dark,
}) {
  final context = <String, Object?>{
    'theme': dark ? 'dark' : 'light',
    'characterName': _clip(session.character.name),
    'turns': const [],
  };
  final rows = <Map<String, Object?>>[];
  var size = jsonEncode(context).length;
  for (final turn in session.turns.reversed) {
    final user = pluginUserText(turn);
    final assistant = pluginAssistantText(turn, sessionId: session.id);
    if (user.isEmpty && assistant.isEmpty) continue;
    final row = <String, Object?>{
      'id': turn.id,
      'userText': user,
      'assistantText': assistant,
      'status': turn.status.name,
    };
    size += jsonEncode(row).length + (rows.isEmpty ? 0 : 1);
    if (size > localPluginMaxContextUnits) break;
    rows.add(row);
    if (rows.length == _maxTurns) break;
  }
  context['turns'] = rows.reversed.toList(growable: false);
  return context;
}

String _clip(String text) {
  if (text.length <= _maxText) return text;
  final last = text.codeUnitAt(_maxText - 1);
  return text.substring(
    0,
    last >= 0xd800 && last <= 0xdbff ? _maxText - 1 : _maxText,
  );
}
