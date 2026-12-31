// 解码原生聊天文件与插件解析草稿，为消息分配本机身份并接入会话存档。
import 'dart:isolate';

import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_import_draft.dart';
import '../../domain/models/chat_import_source.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_message_stream.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_reply.dart';
import '../../domain/models/chat_session_snapshot.dart';
import '../../domain/models/chat_transfer_failure.dart';
import '../../domain/models/chat_turn.dart';
import 'chat_export_document.dart';

abstract final class ChatImportDraftCodec {
  static const maxFileBytes = 8 * 1024 * 1024;
  static const maxDraftBytes = 16 * 1024 * 1024;

  static Future<ChatImportDraft> decode(List<int> bytes, {String? pluginId}) =>
      Isolate.run(() => _decode(bytes, pluginId: pluginId));

  static Future<ChatImportDraft> decodeNative(List<int> bytes) =>
      Isolate.run(() => _decode(bytes, native: true));

  static ChatImportDraft _decode(
    List<int> bytes, {
    bool native = false,
    String? pluginId,
  }) {
    if (bytes.length >
        (native ? ChatExportDocument.maxNativeBytes : maxDraftBytes)) {
      throw const ChatTransferFailure(ChatTransferIssue.tooLarge);
    }
    final root = _object(
      decodeStrictJson(bytes, maxDepth: 68, rejectDuplicateKeys: true),
    );
    final format = native ? ChatExportDocument.nativeFormat : 'nyx-chat-import';
    if (root['format'] != format || root['version'] != 1) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    final rows = root['messages'];
    if (rows is! List || (!native && rows.isEmpty)) {
      throw const ChatTransferFailure(ChatTransferIssue.malformed);
    }
    if (rows.length > ChatMessageStream.maxMessages) {
      throw const ChatTransferFailure(ChatTransferIssue.tooLarge);
    }
    if (root.containsKey('archive')) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }

    // 插件声明消息顺序、开场和回合关系，宿主只分配本机身份并校验原生流。
    final metadata = _object(root['metadata'] ?? const <String, Object?>{});
    final characterVariables = _object(
      root['characterVariables'] ?? const <String, Object?>{},
    );
    final openingVisibility = _visibility(
      root['openingVisibility'] ?? 'visible',
    );
    final messages = rows.map(_object).toList(growable: false);
    return ChatImportDraft(
      (character, now) => Isolate.run(() {
        final records = [
          for (final row in messages)
            _message(
              row,
              characterName: character.name,
              now: now,
              isOpening: _value<bool?>(row['isOpening']) ?? false,
              pluginId: native ? null : pluginId,
            ),
        ];
        final openings = records.where((message) => message.isOpening).toList();
        if (openings.length > 1) {
          throw const ChatTransferFailure(ChatTransferIssue.malformed);
        }
        final stream = ChatMessageStream(
          chatMetadata: _withSource(
            {
              ...metadata,
              'variables': _object(
                metadata['variables'] ?? const <String, Object?>{},
              ),
            },
            native ? null : root['provenance'],
            pluginId: pluginId,
          ),
          characterVariables: characterVariables,
          openingMessageId: openings.firstOrNull?.id,
          openingVisibility: openingVisibility,
          messages: records,
          turnLinks: _links(root['turnLinks'] ?? const [], messages, records),
        );
        return ChatSessionSnapshot(
          id: 'session-import-${newOpaqueId()}',
          character: character,
          opening: '',
          turns: const [],
          messageStream: stream,
          createdAt: now.toUtc(),
          updatedAt: now.toUtc(),
          revision: 1,
        );
      }),
    );
  }

  static List<ChatTurnLink> _links(
    Object? value,
    List<Map<String, Object?>> rows,
    List<ChatMessageRecord> records,
  ) {
    final links = _value<List<Object?>>(value);
    if (links.length > ChatMessageStream.maxTurns) {
      throw const ChatTransferFailure(ChatTransferIssue.tooLarge);
    }
    final bySourceId = <String, int>{};
    for (var index = 0; index < rows.length; index++) {
      final id = _value<String>(rows[index]['id']);
      if (bySourceId.containsKey(id)) {
        throw const ChatTransferFailure(ChatTransferIssue.malformed);
      }
      bySourceId[id] = index;
    }
    final result = <ChatTurnLink>[];
    for (final value in links) {
      final row = _object(value);
      final assistantIndex =
          bySourceId[_value<String>(row['assistantMessageId'])];
      final userSourceId = _value<String?>(row['userMessageId']);
      final userIndex = bySourceId[userSourceId];
      if (assistantIndex == null ||
          (userSourceId != null && userIndex == null)) {
        throw const ChatTransferFailure(ChatTransferIssue.malformed);
      }
      final assistant = records[assistantIndex];
      final statuses = _value<List<Object?>>(
        rows[assistantIndex]['candidateStatus'],
      );
      final failures = _value<List<Object?>>(
        rows[assistantIndex]['candidateFailure'],
      );
      if (statuses.length != assistant.swipes.length ||
          failures.length != assistant.swipes.length) {
        throw const ChatTransferFailure(ChatTransferIssue.malformed);
      }
      result.add(
        ChatTurnLink(
          state: ChatTurn.withReplies(
            id: 'turn-import-${newOpaqueId()}',
            userText: '',
            replies: [
              for (var index = 0; index < statuses.length; index++)
                _nativeReply(
                  statuses[index],
                  failures[index],
                  assistant.swipes[index],
                ),
            ],
            assistantCandidateIds: assistant.candidateIds,
            selectedReply: assistant.swipeId,
            userVisibility: _visibility(row['userVisibility']),
            assistantVisibility: _visibility(row['assistantVisibility']),
          ),
          userMessageId: userIndex == null ? null : records[userIndex].id,
          assistantMessageId: assistant.id,
        ),
      );
    }
    return result;
  }

  static ChatReply _nativeReply(
    Object? statusValue,
    Object? failureValue,
    String text,
  ) {
    final status = _status(statusValue);
    final failure = _failure(failureValue);
    if ((status == ChatTurnStatus.complete && text.trim().isEmpty) ||
        ((status == ChatTurnStatus.complete ||
                status == ChatTurnStatus.generating) &&
            failure != null) ||
        ((status == ChatTurnStatus.failed ||
                status == ChatTurnStatus.truncated) &&
            failure == null)) {
      throw const ChatTransferFailure(ChatTransferIssue.malformed);
    }
    return ChatReply(status: status, failure: failure);
  }

  static ChatFailureKind? _failure(Object? value) {
    if (value == null) return null;
    for (final kind in ChatFailureKind.values) {
      if (kind.name == value) return kind;
    }
    throw const ChatTransferFailure(ChatTransferIssue.malformed);
  }

  static ChatMessageVisibility _visibility(Object? value) => switch (value) {
    'visible' => ChatMessageVisibility.visible,
    'folded' => ChatMessageVisibility.folded,
    'hidden' => ChatMessageVisibility.hidden,
    'deleted' => ChatMessageVisibility.deleted,
    _ => throw const ChatTransferFailure(ChatTransferIssue.malformed),
  };

  static ChatTurnStatus _status(Object? value) => switch (value) {
    'generating' => ChatTurnStatus.generating,
    'complete' => ChatTurnStatus.complete,
    'failed' => ChatTurnStatus.failed,
    'stopped' => ChatTurnStatus.stopped,
    'truncated' => ChatTurnStatus.truncated,
    _ => throw const ChatTransferFailure(ChatTransferIssue.malformed),
  };

  static ChatMessageRecord _message(
    Map<String, Object?> row, {
    required String characterName,
    required DateTime now,
    bool isOpening = false,
    String? pluginId,
  }) {
    final role = switch (row['role']) {
      'user' => ChatMessageRole.user,
      'assistant' => ChatMessageRole.assistant,
      'system' => ChatMessageRole.system,
      _ => throw const ChatTransferFailure(ChatTransferIssue.malformed),
    };
    final createdAt = _value<String?>(row['createdAt']);
    final swipes = _value<List<Object?>?>(row['swipes']);
    final create = isOpening
        ? ChatMessageRecord.opening
        : ChatMessageRecord.new;
    final extra = _object(row['extra'] ?? const <String, Object?>{});
    final provenance = row['provenance'];
    final record = create(
      id: 'msg-${newOpaqueId()}',
      role: role,
      name:
          _value<String?>(row['name']) ??
          (role == ChatMessageRole.assistant ? characterName : ''),
      hidden: _value<bool?>(row['hidden']) ?? false,
      mes: _value<String>(row['text']),
      createdAt: createdAt == null ? now : DateTime.parse(createdAt),
      swipes: swipes?.map(_value<String>).toList(growable: false),
      swipeId: _value<int?>(row['swipeId']) ?? 0,
      variables: _slots(row['variables']),
      swipeInfo: _slots(row['swipeInfo']),
      // 先分配身份，再包裹公开 extra，避免同名公开字段被当作宿主来源。
      extra: const <String, Object?>{},
    );
    return record.withExtra(
      _withSource(
        extra,
        provenance,
        pluginId: pluginId,
        candidateIds: record.candidateIds,
        baseline: {
          'extra': extra,
          'variables': record.variables,
          'swipeInfo': record.swipeInfo,
        },
        name: record.name,
        createdAt: record.createdAt.toUtc().toIso8601String(),
      ),
    );
  }

  static List<Map<String, Object?>> _slots(Object? value) => [
    for (final item in _value<List<Object?>?>(value) ?? const <Object?>[])
      _object(item ?? const <String, Object?>{}),
  ];

  static Map<String, Object?> _object(Object? value) =>
      _value<Map<String, Object?>>(value);

  static T _value<T>(Object? value) {
    if (value is! T) {
      throw const ChatTransferFailure(ChatTransferIssue.malformed);
    }
    return value;
  }

  static Map<String, Object?> _withSource(
    Map<String, Object?> value,
    Object? provenance, {
    required String? pluginId,
    List<String> candidateIds = const [],
    Map<String, Object?>? baseline,
    String? name,
    String? createdAt,
  }) {
    if (provenance == null) return ChatImportSource.protectPublic(value);
    if (pluginId == null) {
      throw const ChatTransferFailure(ChatTransferIssue.malformed);
    }
    return ChatImportSource.attach(
      value,
      pluginId: pluginId,
      provenance: _object(provenance),
      candidateIds: candidateIds,
      baseline: baseline ?? value,
      name: name,
      createdAt: createdAt,
    );
  }
}
