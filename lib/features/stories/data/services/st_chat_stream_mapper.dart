// 在 ST 原始字段与 v17 消息流之间保留归档和候选索引，并将消息修改合并回 JSONL。
import 'package:nyx/features/library/domain/models/character_card.dart';

import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_message_stream.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_session_failure.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_transfer_failure.dart';
import '../../domain/models/chat_turn.dart';
import '../models/st_chat_document.dart';
import 'st_chat_archive.dart';
import 'st_chat_candidate_window.dart';
import 'st_chat_message_data.dart';
import 'st_chat_wire_value.dart';

/// 消息流保存本地候选身份，归档保存源字段；写回时仅合并可证明来源的槽。
abstract final class StChatStreamMapper {
  static ChatMessageStream decode(
    StChatDocument document, {
    required CharacterCard character,
    required DateTime now,
  }) {
    final messages = <ChatMessageRecord>[];
    for (final row in document.messages) {
      try {
        final candidates = StChatCandidateWindow.fromRow(row);
        final name =
            row.name ??
            (row.isUser
                ? (document.header.fields['user_name'] as String? ?? '')
                : character.name);
        final date = _date(row.fields['send_date'], now);
        final archive = StChatArchive.payload(
          row.fields,
          name: name,
          createdAt: date.toIso8601String(),
        );
        final id = StChatArchive.messageId(archive);
        messages.add(
          ChatMessageRecord(
            id: id,
            role: _role(row),
            name: name,
            hidden: row.isHidden,
            mes: row.text,
            createdAt: date,
            swipes: candidates.texts,
            swipeId: candidates.selected,
            // 身份按源槽位编号，窗口外候选也能在写回时被识别。
            candidateIds: candidates.candidateIds(id),
            variables: candidates.variables,
            swipeInfo: candidates.info,
            extra: {...?row.extra, StChatArchive.key: archive},
          ),
        );
      } on ChatSessionFailure catch (failure) {
        _sessionFailure(failure, row.sourceLineNumber);
      }
    }
    final metadata =
        document.header.fields['chat_metadata']! as Map<String, Object?>;
    try {
      return ChatMessageStream(
        messages: messages,
        chatMetadata: {
          ...metadata,
          // Preserve null/scalar/absent variables in the raw header archive.
          'variables': metadata['variables'] is Map<String, Object?>
              ? metadata['variables']
              : <String, Object?>{},
          StChatArchive.key: StChatArchive.payload(document.header.fields),
        },
      );
    } on ChatSessionFailure catch (failure) {
      // Aggregate stream budgets are file errors, not a particular bad row.
      _sessionFailure(failure);
    }
  }

  static StChatDocument encode(
    ChatSessionSnapshot snapshot, {
    required String userName,
  }) {
    try {
      final stream = snapshot.messageStream;
      final deleted = <String>{
        if (stream.openingVisibility == ChatMessageVisibility.deleted)
          ?stream.openingMessageId,
        for (final link in stream.turnLinks) ...[
          if (link.state.userVisibility == ChatMessageVisibility.deleted)
            ?link.userMessageId,
          if (link.state.assistantVisibility == ChatMessageVisibility.deleted)
            link.assistantMessageId,
        ],
      };
      final turns = {for (final turn in snapshot.turns) turn.id: turn};
      final legacyReplies = {
        for (final link in stream.turnLinks)
          link.assistantMessageId: turns[link.state.id] ?? link.state,
      };
      return StChatDocument(
        header: _header(stream, snapshot, userName),
        messages: [
          for (final message in stream.messages)
            if (!deleted.contains(message.id))
              _message(message, userName, legacyReplies[message.id]),
        ],
      );
    } on ChatSessionFailure catch (failure) {
      _sessionFailure(failure);
    }
  }

  static StChatHeader _header(
    ChatMessageStream stream,
    ChatSessionSnapshot snapshot,
    String userName,
  ) {
    return archivedHeader(snapshot.id, stream.chatMetadata) ??
      StChatHeader.fromJson({
        'user_name': userName,
        // 原生聊天的历史角色名来自已有消息，角色卡更新不改写旧 JSONL 头。
        'character_name':
            stream.opening?.name ??
            stream.messages
                .where((message) => message.role == ChatMessageRole.assistant)
                .firstOrNull
                ?.name ??
            snapshot.character.name,
        'create_date': snapshot.createdAt.toUtc().toIso8601String(),
        'chat_metadata': stream.chatMetadata,
      });
  }

  /// Restores fields from an imported header and applies current metadata.
  static StChatHeader? archivedHeader(
    String sessionId,
    Map<String, Object?> metadata,
  ) {
    final archive = StChatArchive.header(sessionId, metadata);
    if (archive == null) return null;
    final fields = archive['fields']! as Map<String, Object?>;
    final original = fields['chat_metadata']! as Map<String, Object?>;
    final current = StChatMessageData.envelopePayload(
      metadata,
      original,
    );
    final baseline = <String, Object?>{
      ...original,
      'variables': original['variables'] is Map<String, Object?>
          ? original['variables']
          : <String, Object?>{},
    };
    return StChatHeader.fromJson({
      ...fields,
      'chat_metadata': _merge(original, baseline, current),
    });
  }

  static StChatMessage _message(
    ChatMessageRecord message,
    String userName,
    ChatTurn? legacy,
  ) => archivedMessage(message) ?? _nativeMessage(message, userName, legacy);

  /// Restores an imported record with its edits and original candidate slots.
  static StChatMessage? archivedMessage(ChatMessageRecord message) {
    final archive = StChatArchive.message(message.id, message.extra);
    if (archive == null) return null;
    final row = StChatMessage.fromJson(
      archive['fields']! as Map<String, Object?>,
    );
    final baseline = StChatCandidateWindow.fromRow(row);
    final fields = <String, Object?>{...row.fields};
    if (message.mes != row.text) {
      fields['mes'] = message.mes;
    }
    if (message.name != archive['name']) {
      fields['name'] = message.name;
    }
    if (message.createdAt.toUtc().toIso8601String() != archive['createdAt']) {
      fields['send_date'] = message.createdAt.toUtc().toIso8601String();
    }
    if (message.hidden != row.isHidden) {
      fields['is_system'] = message.hidden;
      if (fields.containsKey('is_hidden')) {
        fields['is_hidden'] = message.hidden;
      }
    }
    final extra = StChatMessageData.envelopePayload(
      message.extra,
      row.extra ?? const <String, Object?>{},
    );
    if (message.role != _role(row)) {
      fields['is_user'] = message.role == ChatMessageRole.user;
      if (message.role == ChatMessageRole.system) {
        extra['type'] = 'narrator';
      } else if (extra['type'] == 'narrator' || extra['type'] == 'comment') {
        extra.remove('type');
      }
    }
    final state = archive['extraState'];
    if (state == 'absent') {
      fields.remove('extra');
    } else if (state == 'null') {
      fields['extra'] = null;
    } else if (state == 'object' ||
        !StChatWireValue.same(extra, row.extra ?? const <String, Object?>{})) {
      fields['extra'] = extra;
    }
    _mergeCandidates(fields, row, baseline, message, archive);
    return StChatMessage.fromJson(fields);
  }

  static StChatMessage _nativeMessage(
    ChatMessageRecord message,
    String userName,
    ChatTurn? legacy,
  ) {
    final fields = <String, Object?>{
      'name': message.name.isEmpty && message.role == ChatMessageRole.user
          ? userName
          : message.name,
      'is_user': message.role == ChatMessageRole.user,
      'is_system': message.hidden,
      'send_date': message.createdAt.toUtc().toIso8601String(),
      'mes': message.mes,
      'swipes': message.swipes,
      'swipe_id': message.swipeId,
      'variables': message.variables,
      'swipe_info': [
        for (var index = 0; index < message.swipeInfo.length; index++)
          if (index == message.swipeId &&
              message.role == ChatMessageRole.system)
            {...message.swipeInfo[index], 'type': 'narrator'}
          else
            message.swipeInfo[index],
      ],
      'extra': {
        ...message.extra,
        if (message.role == ChatMessageRole.system) 'type': 'narrator',
      },
    };
    // v16 snapshots synthesize a single-candidate stream. Keep complete reply
    // variants until the owner integrates v16 migration. Imported archives and
    // explicit stream candidate lists never use this compatibility fallback.
    if (legacy != null && legacy.replies.length > 1) {
      final complete = [
        for (final (index, reply) in legacy.replies.indexed)
          if (reply.status == ChatTurnStatus.complete &&
              reply.text.trim().isNotEmpty)
            index,
      ];
      if (complete.isNotEmpty) {
        final selected = complete.contains(legacy.selectedReply)
            ? complete.indexOf(legacy.selectedReply)
            : complete.length - 1;
        fields['swipes'] = [
          for (final index in complete) legacy.replies[index].text,
        ];
        fields['swipe_id'] = selected;
        fields['mes'] = legacy.replies[complete[selected]].text;
        // Filtering legacy incomplete replies must move their candidate data
        // with the text. Migrated v16 and native streams can carry independent
        // variables and rule state even when their reply bodies are identical.
        fields['variables'] = [
          for (final index in complete) message.variables[index],
        ];
        final info = fields['swipe_info']! as List;
        fields['swipe_info'] = [for (final index in complete) info[index]];
      }
    }
    return StChatMessage.fromJson(fields);
  }

  static void _mergeCandidates(
    Map<String, Object?> fields,
    StChatMessage row,
    StChatCandidateWindow baseline,
    ChatMessageRecord message,
    Map<String, Object?> archive,
  ) {
    final indices = baseline.checkedSourceOrder(message, archive);
    final structural =
        indices.length != baseline.sourceIndices.length ||
        indices.asMap().entries.any(
          (entry) => entry.value != baseline.sourceIndices[entry.key],
        );
    final swipes = structural && baseline.hasSourceSelection
        ? <String>[
            ...row.swipes.take(baseline.windowStart),
            ...message.swipes,
            ...row.swipes.skip(baseline.sourceIndices.last + 1),
          ]
        : structural
        ? [...message.swipes]
        : [...row.swipes];
    var changed = structural;
    if (!structural && baseline.hasSourceSelection) {
      for (var index = 0; index < message.swipes.length; index++) {
        if (message.swipes[index] != baseline.texts[index]) {
          swipes[indices[index]] = message.swipes[index];
          changed = true;
        }
      }
    }
    if (changed) {
      fields['swipes'] = swipes;
    }
    if (structural || message.swipeId != baseline.selected) {
      fields['swipe_id'] = structural
          ? baseline.windowStart + message.swipeId
          : indices[message.swipeId];
    }
    if (structural ||
        message.swipeId != baseline.selected ||
        message.mes != row.text) {
      fields['mes'] = message.mes;
    }
    void mergeSlots(
      String key,
      List<Object?>? original,
      List<Map<String, Object?>> before,
      List<Map<String, Object?>> after,
    ) {
      if (structural) {
        // The wire swipe slice is replaced in current candidate-ID order.
        // Move its aligned data slice the same way, retaining opaque values on
        // both sides of the frozen window instead of writing to old positions.
        if (original == null && after.every((value) => value.isEmpty)) {
          return;
        }
        final start = baseline.hasSourceSelection ? baseline.windowStart : 0;
        final end = baseline.hasSourceSelection
            ? baseline.sourceIndices.last
            : -1;
        final result = <Object?>[...?(original?.take(start))];
        while (result.length < start) {
          result.add(null);
        }
        for (var index = 0; index < after.length; index++) {
          final source = indices[index];
          final oldIndex = baseline.sourceIndices.indexOf(source);
          final unchanged =
              baseline.hasSourceSelection &&
              oldIndex >= 0 &&
              StChatWireValue.same(before[oldIndex], after[index]);
          if (unchanged) {
            if (original != null && source < original.length) {
              result.add(original[source]);
            } else {
              result.add(null);
            }
          } else {
            result.add(after[index]);
          }
        }
        if (original != null) {
          result.addAll(original.skip(end + 1));
        }
        fields[key] = result;
        return;
      }
      List<Object?>? result;
      for (var index = 0; index < after.length; index++) {
        if (index < before.length &&
            StChatWireValue.same(before[index], after[index])) {
          continue;
        }
        result ??= [...?original];
        while (result.length <= indices[index]) {
          result.add(null);
        }
        result[indices[index]] = after[index];
      }
      if (result != null) {
        fields[key] = result;
      }
    }

    mergeSlots(
      'variables',
      row.variables,
      baseline.variables,
      message.variables,
    );
    final info = StChatMessageData.mergedSwipeInfo(
      row,
      baseline,
      message,
      archive,
      indices,
      targetOrder: structural
          ? [
              for (var index = 0; index < message.swipes.length; index++)
                (baseline.hasSourceSelection ? baseline.windowStart : 0) +
                    index,
            ]
          : null,
    );
    if (structural || !StChatWireValue.same(info, row.swipeInfo)) {
      fields['swipe_info'] = info;
    }
  }

  static Map<String, Object?> _merge(
    Map<String, Object?> original,
    Map<String, Object?> baseline,
    Map<String, Object?> current,
  ) {
    final result = {...original};
    for (final key in {...baseline.keys, ...current.keys}) {
      if (!current.containsKey(key)) {
        result.remove(key);
      } else if (!baseline.containsKey(key) ||
          !StChatWireValue.same(current[key], baseline[key])) {
        result[key] = current[key];
      }
    }
    return result;
  }

  static ChatMessageRole _role(StChatMessage row) => row.isUser
      ? ChatMessageRole.user
      : row.isNarrator || row.isComment
      ? ChatMessageRole.system
      : ChatMessageRole.assistant;

  static DateTime _date(Object? value, DateTime fallback) =>
      (value is String && value.length <= 64 ? DateTime.tryParse(value) : null)
          ?.toUtc() ??
      fallback.toUtc();

  static Never _sessionFailure(ChatSessionFailure failure, [int? line]) =>
      throw ChatTransferFailure(
        failure.kind == ChatSessionFailureKind.tooLarge
            ? ChatTransferIssue.tooLarge
            : ChatTransferIssue.malformed,
        lineNumber: line,
      );
}
