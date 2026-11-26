// 按白名单编解码有界 JSONL，交换已完成的替代回复并保留选中位置。
import 'dart:convert';
import 'dart:typed_data';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_transfer_failure.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/models/chat_reply.dart';
import 'chat_session_mapper.dart';

abstract final class ChatJsonlCodec {
  static const maxBytes = 8 * 1024 * 1024;
  static const maxMessages = 2049;
  static const maxLineBytes = 2 * 1024 * 1024;

  static ChatSessionSnapshot decode(List<int> bytes, {required CharacterCard character, required DateTime now}) {
    if (bytes.length > maxBytes) _fail(ChatTransferIssue.tooLarge);
    try {
      var source = utf8.decode(bytes, allowMalformed: false);
      if (source.startsWith('﻿')) source = source.substring(1);
      final lines = source.split('\n');
      if (lines.last.trim().isEmpty) lines.removeLast();
      if (lines.length < 2 || lines.length > maxMessages + 1) _fail(ChatTransferIssue.unsupported);
      Map<String, Object?> row(String line) {
        if (utf8.encode(line).length > maxLineBytes) _fail(ChatTransferIssue.tooLarge);
        final value = jsonDecode(line);
        if (value is! Map<String, Object?>) _fail(ChatTransferIssue.malformed);
        return value;
      }
      final header = row(lines.first);
      if (header['chat_metadata'] is! Map || header['user_name'] is! String || header['character_name'] is! String) {
        _fail(ChatTransferIssue.malformed);
      }
      final turns = <ChatTurn>[];
      final openings = <String>[];
      String? pending;
      var started = false;
      for (final line in lines.skip(1)) {
        final message = row(line);
        final text = message['mes'];
        if (text is! String || text.contains('\u0000') || message['is_user'] is! bool ||
            (message.containsKey('is_system') && message['is_system'] is! bool)) {
          _fail(ChatTransferIssue.malformed);
        }
        // ST uses is_system for messages excluded from prompts. Do not resurrect them.
        if (message['is_system'] == true) _fail(ChatTransferIssue.unsupported);
        if (message['is_user'] == true) {
          if (pending != null || text.trim().isEmpty) _fail(ChatTransferIssue.unsupported);
          if (text.length > ChatSessionMapper.maxUserText) _fail(ChatTransferIssue.tooLarge);
          started = true;
          pending = text;
        } else if (pending == null) {
          if (started) _fail(ChatTransferIssue.unsupported);
          openings.add(text);
        } else {
          final alternatives = _replies(message, text);
          turns.add(ChatTurn.withReplies(id: 'turn-${newOpaqueId()}', userText: pending,
            replies: alternatives.$1, selectedReply: alternatives.$2));
          pending = null;
        }
      }
      if (pending != null || turns.isEmpty && openings.every((text) => text.trim().isEmpty)) _fail(ChatTransferIssue.unsupported);
      final opening = openings.join('\n');
      if (opening.length > ChatSessionMapper.maxCharacterText) _fail(ChatTransferIssue.tooLarge);
      final snapshot = ChatSessionSnapshot(id: 'session-${newOpaqueId()}', character: character,
        opening: opening, createdAt: now.toUtc(), updatedAt: now.toUtc(), revision: 1, turns: turns);
      ChatSessionMapper.encodeBytes(snapshot);
      return snapshot;
    } on FormatException { _fail(ChatTransferIssue.malformed); }
  }

  static Uint8List encode(ChatSessionSnapshot snapshot, {required String userName}) {
    final output = BytesBuilder(copy: false);
    var messages = 0;
    void add(Map<String, Object?> row) {
      final bytes = utf8.encode('${jsonEncode(row)}\n');
      if (bytes.length > maxLineBytes || output.length + bytes.length > maxBytes) _fail(ChatTransferIssue.tooLarge);
      output.add(bytes);
    }
    void message(String text, bool user, {List<String>? swipes, int? selected}) {
      if (++messages > maxMessages) _fail(ChatTransferIssue.tooLarge);
      add({'name': user ? userName : snapshot.character.name, 'is_user': user, 'is_system': false,
        'send_date': snapshot.updatedAt.toUtc().toIso8601String(), 'mes': text,
        if (swipes != null) ...{'swipes': swipes, 'swipe_id': selected},
        'extra': <String, Object?>{}});
    }
    add({'user_name': userName, 'character_name': snapshot.character.name,
      'create_date': snapshot.createdAt.toUtc().toIso8601String(), 'chat_metadata': <String, Object?>{}});
    if (snapshot.openingVisibility.includedInHistory && snapshot.opening.trim().isNotEmpty) message(snapshot.opening, false);
    for (final turn in snapshot.turns) {
      // Portable JSONL contains only complete pairs; readable export handles single sides.
      if (!turn.userVisibility.includedInHistory ||
          !turn.assistantVisibility.includedInHistory || turn.userText.trim().isEmpty) {
        continue;
      }
      final eligible = [for (final entry in turn.replies.indexed)
        if (entry.$2.status == ChatTurnStatus.complete && entry.$2.text.trim().isNotEmpty) entry];
      if (eligible.isEmpty) {
        continue;
      }
      var selected = eligible.indexWhere((entry) => entry.$1 == turn.selectedReply);
      if (selected < 0) {
        selected = eligible.indexWhere((entry) => entry.$1 > turn.selectedReply);
        if (selected < 0) {
          selected = eligible.length - 1;
        }
      }
      final texts = [for (final entry in eligible) entry.$2.text];
      message(turn.userText, true);
      message(texts[selected], false, swipes: texts, selected: selected);
    }
    if (messages == 0) _fail(ChatTransferIssue.unsupported);
    return output.takeBytes();
  }

  static (List<ChatReply>, int) _replies(Map<String, Object?> message, String text) {
    if (text.length > ChatSessionMapper.maxAssistantText) {
      _fail(ChatTransferIssue.tooLarge);
    }
    final swipes = message['swipes'];
    final selected = message['swipe_id'];
    if (swipes is List && swipes.isNotEmpty && selected is int &&
        selected >= 0 && selected < swipes.length &&
        swipes.every((value) => value is String && value.trim().isNotEmpty && !value.contains('\u0000'))) {
      if (swipes.any((value) => (value as String).length > ChatSessionMapper.maxAssistantText)) {
        _fail(ChatTransferIssue.tooLarge);
      }
      // A bounded window always includes the selected source reply.
      final start = selected >= ChatTurn.maxReplies ? selected - ChatTurn.maxReplies + 1 : 0;
      final end = start + ChatTurn.maxReplies < swipes.length ? start + ChatTurn.maxReplies : swipes.length;
      return ([for (final value in swipes.sublist(start, end))
        ChatReply(text: value as String, status: ChatTurnStatus.complete)], selected - start);
    }
    if (text.trim().isEmpty) {
      _fail(ChatTransferIssue.unsupported);
    }
    return ([ChatReply(text: text, status: ChatTurnStatus.complete)], 0);
  }

  static Never _fail(ChatTransferIssue issue) => throw ChatTransferFailure(issue);
}
