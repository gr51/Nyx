// 按当前快照白名单编解码有界 JSONL，不保存或回填旧正文与回复变体。
import 'dart:convert';
import 'dart:typed_data';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_transfer_failure.dart';
import '../../domain/models/chat_turn.dart';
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
          if (text.trim().isEmpty) _fail(ChatTransferIssue.unsupported);
          if (text.length > ChatSessionMapper.maxAssistantText) _fail(ChatTransferIssue.tooLarge);
          turns.add(ChatTurn(id: 'turn-${newOpaqueId()}', userText: pending,
            assistantText: text, status: ChatTurnStatus.complete));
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
    void message(String text, bool user) {
      if (++messages > maxMessages) _fail(ChatTransferIssue.tooLarge);
      add({'name': user ? userName : snapshot.character.name, 'is_user': user, 'is_system': false,
        'send_date': snapshot.updatedAt.toUtc().toIso8601String(), 'mes': text, 'extra': <String, Object?>{}});
    }
    add({'user_name': userName, 'character_name': snapshot.character.name,
      'create_date': snapshot.createdAt.toUtc().toIso8601String(), 'chat_metadata': <String, Object?>{}});
    if (snapshot.openingVisibility.includedInHistory && snapshot.opening.trim().isNotEmpty) message(snapshot.opening, false);
    for (final turn in snapshot.turns) {
      // Portable JSONL contains only complete pairs; readable export handles single sides.
      if (turn.status != ChatTurnStatus.complete || !turn.userVisibility.includedInHistory ||
          !turn.assistantVisibility.includedInHistory || turn.userText.trim().isEmpty || turn.assistantText.trim().isEmpty) {
        continue;
      }
      message(turn.userText, true);
      message(turn.assistantText, false);
    }
    if (messages == 0) _fail(ChatTransferIssue.unsupported);
    return output.takeBytes();
  }

  static Never _fail(ChatTransferIssue issue) => throw ChatTransferFailure(issue);
}
