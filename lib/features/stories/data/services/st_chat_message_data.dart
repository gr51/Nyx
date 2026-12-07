// 隔离 JSONL 内部归档、消息 extra、选中候选信息和未知字段，供公开消息 API 装配。
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_import_source.dart';
import '../../domain/models/chat_message_record.dart';
import '../../domain/models/chat_transfer_failure.dart';
import '../models/st_chat_document.dart';
import 'st_chat_archive.dart';
import 'st_chat_candidate_window.dart';
import 'st_chat_wire_value.dart';

enum StChatObjectState { absent, nullValue, object }

/// Only these fields may be handed to the public message mapper. Never expose
/// ChatMessageRecord.extra directly. All values are immutable JSON data.
final class StChatMessageData {
  StChatMessageData._(
    this._recordRole, {
    required this.envelopeExtra,
    required this.hasEnvelopeExtra,
    required this.selectedSwipeInfo,
    required this.selectedSwipeInfoState,
    required this.unknownFields,
    required this.window,
    this._projectRole = false,
  });

  final Map<String, Object?>? envelopeExtra;
  final bool hasEnvelopeExtra;
  final Map<String, Object?>? selectedSwipeInfo;
  final StChatObjectState selectedSwipeInfoState;
  final Map<String, Object?> unknownFields;
  final StChatCandidateWindow? window;
  final ChatMessageRole _recordRole;
  final bool _projectRole;

  /// Empty selected info is authoritative; only null/missing falls back.
  Map<String, Object?> get extra =>
      selectedSwipeInfo ?? envelopeExtra ?? const <String, Object?>{};

  /// Use this projection after selecting/editing a swipe. The frozen record's
  /// role is an import-time projection and selectSwipe does not recompute it.
  ChatMessageRole get role =>
      !_projectRole || _recordRole == ChatMessageRole.user
      ? _recordRole
      : extra['type'] == 'narrator' || extra['type'] == 'comment'
      ? ChatMessageRole.system
      : ChatMessageRole.assistant;

  static const _known = {
    'mes',
    'name',
    'is_user',
    'is_system',
    'is_hidden',
    'send_date',
    'swipes',
    'swipe_id',
    'variables',
    'swipe_info',
    'extra',
  };

  /// A native message has no archive: even a same-name user key is inert data.
  /// Imported IDs with a missing, changed or unbound archive fail explicitly.
  static StChatMessageData read(ChatMessageRecord message) {
    final source = ChatImportSource.read(message.extra);
    if (source != null) {
      final envelope = ChatImportSource.publicData(message.extra);
      final states = source['swipeInfoState'] as Map<String, Object?>?;
      final state = states?[message.candidateIds[message.swipeId]];
      final infoState = message.selectedInfo.isNotEmpty || state == 'object'
          ? StChatObjectState.object
          : state == 'null'
          ? StChatObjectState.nullValue
          : StChatObjectState.absent;
      final extraState = source['extraState'] ?? 'object';
      return StChatMessageData._(
        message.role,
        envelopeExtra: envelope.isNotEmpty || extraState == 'object'
            ? envelope
            : null,
        hasEnvelopeExtra: envelope.isNotEmpty || extraState != 'absent',
        selectedSwipeInfo: infoState == StChatObjectState.object
            ? message.selectedInfo
            : null,
        selectedSwipeInfoState: infoState,
        unknownFields: const {},
        window: null,
        projectRole:
            source.containsKey('extraState') ||
            source.containsKey('swipeInfoState'),
      );
    }
    final archive = StChatArchive.message(message.id, message.extra);
    if (archive == null) {
      return StChatMessageData._(
        message.role,
        envelopeExtra: ChatImportSource.publicData(message.extra),
        hasEnvelopeExtra: true,
        // Native records have no wire presence metadata: an aligned empty
        // slot is their default. An imported explicit {} is handled below.
        selectedSwipeInfo: message.selectedInfo.isEmpty
            ? null
            : message.selectedInfo,
        selectedSwipeInfoState: message.selectedInfo.isEmpty
            ? StChatObjectState.absent
            : StChatObjectState.object,
        unknownFields: const {},
        window: null,
      );
    }
    final row = StChatMessage.fromJson(
      archive['fields']! as Map<String, Object?>,
    );
    final window = StChatCandidateWindow.fromRow(row);
    final envelope = envelopePayload(
      message.extra,
      row.extra ?? const <String, Object?>{},
    );
    final sourceOrder = window.checkedSourceOrder(message, archive);
    final info = mergedSwipeInfo(row, window, message, archive, sourceOrder);
    final sourceIndex = sourceOrder[message.swipeId];
    final hasSelected = info != null && sourceIndex < info.length;
    final selected = hasSelected
        ? info[sourceIndex] as Map<String, Object?>?
        : null;
    final changed = !StChatWireValue.same(
      envelope,
      row.extra ?? const <String, Object?>{},
    );
    final state = archive['extraState'];
    return StChatMessageData._(
      message.role,
      envelopeExtra: state == 'null' || state == 'absent'
          ? null
          : state == 'object' || changed || row.extra != null
          ? StChatWireValue.object(envelope)
          : null,
      hasEnvelopeExtra: state == 'absent'
          ? false
          : state != null || changed || row.fields.containsKey('extra'),
      selectedSwipeInfo: selected,
      selectedSwipeInfoState: !hasSelected
          ? StChatObjectState.absent
          : selected == null
          ? StChatObjectState.nullValue
          : StChatObjectState.object,
      unknownFields: StChatWireValue.object({
        for (final entry in row.fields.entries)
          if (!_known.contains(entry.key)) entry.key: entry.value,
      }),
      window: window,
      projectRole: true,
    );
  }

  /// Replace public effective extra: target selected swipe_info if it exists,
  /// otherwise the message envelope. The internal archive is never patched.
  /// Unknown envelope fields and a real user key named _nyx_st_jsonl survive.
  static ChatMessageRecord replaceExtra(
    ChatMessageRecord message,
    Map<String, Object?> value,
  ) {
    final data = read(message);
    if (data.selectedSwipeInfo != null) {
      return replaceSelectedSwipeInfo(message, value);
    }
    return replaceEnvelopeExtra(message, value);
  }

  /// 按调用方保留的源槽更新原窗口中的正文；结构变更不在此接口内。
  static ChatMessageRecord replaceWindowCandidates(
    ChatMessageRecord message, {
    required List<int> sourceOrder,
    required List<String> texts,
    int? selected,
  }) {
    final window = read(message).window;
    final index = selected ?? message.swipeId;
    if (window == null ||
        !window.hasSourceSelection ||
        texts.length != message.swipes.length ||
        texts.length != message.candidateIds.length ||
        index < 0 ||
        index >= texts.length) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    final archive = StChatArchive.message(message.id, message.extra);
    if (archive == null) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    final mapped = window.checkedSourceOrder(message, archive);
    if (mapped.length != sourceOrder.length) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    for (var i = 0; i < mapped.length; i++) {
      if (mapped[i] != sourceOrder[i]) {
        throw const ChatTransferFailure(ChatTransferIssue.unsupported);
      }
    }
    return ChatMessageRecord(
      id: message.id,
      role: message.role,
      name: message.name,
      hidden: message.hidden,
      mes: texts[index],
      createdAt: message.createdAt,
      swipes: texts,
      candidateIds: message.candidateIds,
      swipeId: index,
      variables: message.variables,
      swipeInfo: message.swipeInfo,
      extra: message.extra,
    );
  }

  /// Explicitly writes selected swipe_info, including an empty object. Null
  /// writes a null slot; remove removes a trailing slot only. An interior
  /// removal would shift source identities and is rejected with unsupported.
  /// Native records cannot distinguish an explicit empty slot from their
  /// default slot, or persist null/absence, until typed source data lands.
  static ChatMessageRecord replaceSelectedSwipeInfo(
    ChatMessageRecord message,
    Map<String, Object?>? value, {
    bool remove = false,
  }) {
    if (remove && value != null) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    final source = ChatImportSource.read(message.extra);
    if (source != null) {
      final originalIds = (source['candidateIds']! as List)
          .cast<String>()
          .toSet();
      final states = source['swipeInfoState'] as Map<String, Object?>?;
      return _copy(
        message,
        extra: {
          ...message.extra,
          ChatImportSource.key: ChatImportSource.freeze({
            ...source,
            'swipeInfoState': {
              for (final entry
                  in states?.entries ?? const <MapEntry<String, Object?>>[])
                if (originalIds.contains(entry.key) ||
                    message.candidateIds.contains(entry.key))
                  entry.key: entry.value,
              message.candidateIds[message.swipeId]: remove
                  ? 'absent'
                  : value == null
                  ? 'null'
                  : 'object',
            },
          }),
        },
        info: [
          for (var index = 0; index < message.swipeInfo.length; index++)
            index == message.swipeId
                ? value ?? const <String, Object?>{}
                : message.swipeInfo[index],
        ],
      );
    }
    final archive = StChatArchive.message(message.id, message.extra);
    if (archive == null && (remove || value == null || value.isEmpty)) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    var extra = message.extra;
    if (archive != null) {
      final row = StChatMessage.fromJson(
        archive['fields']! as Map<String, Object?>,
      );
      final window = StChatCandidateWindow.fromRow(row);
      final source = window.checkedSourceOrder(
        message,
        archive,
      )[message.swipeId];
      extra = {
        ...extra,
        StChatArchive.key: StChatArchive.withSwipeInfoState(
          archive,
          source,
          remove
              ? 'absent'
              : value == null
              ? 'null'
              : 'object',
          appendedCandidateId: message.swipeId >= window.sourceIndices.length
              ? message.candidateIds[message.swipeId]
              : null,
          currentCandidateIds: message.candidateIds,
        ),
      };
    }
    final result = _copy(
      message,
      extra: extra,
      info: [
        for (var index = 0; index < message.swipeInfo.length; index++)
          index == message.swipeId
              ? value ?? const <String, Object?>{}
              : message.swipeInfo[index],
      ],
    );
    // Reject impossible removals at the API boundary as well as on export.
    read(result);
    return result;
  }

  /// Internal merge used by the export path and the public projection alike.
  /// It preserves the original array's absence/null/short length and untouched
  /// slots. State tags express edits the frozen nonnullable info maps cannot.
  static List<Object?>? mergedSwipeInfo(
    StChatMessage row,
    StChatCandidateWindow window,
    ChatMessageRecord message,
    Map<String, Object?> archive,
    List<int> sourceOrder, {
    List<int>? targetOrder,
  }) {
    final original = row.swipeInfo;
    final targets = targetOrder ?? sourceOrder;
    List<Object?>? result;
    for (var index = 0; index < message.swipeInfo.length; index++) {
      final source = targets[index];
      final baselineIndex = window.sourceIndices.indexOf(source);
      if (baselineIndex >= 0 &&
          baselineIndex < window.info.length &&
          StChatWireValue.same(
            window.info[baselineIndex],
            message.swipeInfo[index],
          )) {
        continue;
      }
      result ??= [...?original];
      while (result.length <= source) {
        result.add(null);
      }
      result[source] = message.swipeInfo[index];
    }
    final edits = archive['swipeInfoState'] as Map<String, Object?>?;
    if (edits != null) {
      final statesBySource = <int, String>{};
      for (final entry in edits.entries) {
        final archivedSource = int.tryParse(entry.key);
        if (archivedSource != null) {
          // 旧位置标签仅能绑定原窗口；不能把旧追加槽的编辑继承给新候选。
          if (!window.sourceIndices.contains(archivedSource)) {
            throw const ChatTransferFailure(ChatTransferIssue.unsupported);
          }
          statesBySource[archivedSource] = entry.value! as String;
        } else {
          final index = message.candidateIds.indexOf(entry.key);
          if (index >= window.sourceIndices.length) {
            statesBySource[sourceOrder[index]] = entry.value! as String;
          }
        }
      }
      final indices = statesBySource.keys.toList()..sort();
      // 从尾部移除可保留其余源槽的位置；拒绝会移位的中间删除。
      for (final source in indices.reversed) {
        final state = statesBySource[source];
        final index = sourceOrder.indexOf(source);
        if (state == 'absent') {
          final current = result ?? original;
          if (current == null || source >= current.length) {
            continue;
          }
          if (source < current.length - 1) {
            throw const ChatTransferFailure(ChatTransferIssue.unsupported);
          }
          result ??= [...current];
          result.removeLast();
        } else {
          result ??= [...?original];
          while (result.length <= source) {
            result.add(null);
          }
          result[source] = state == 'null' ? null : message.swipeInfo[index];
        }
      }
    }
    return result == null ? original : List<Object?>.unmodifiable(result);
  }

  /// 替换公开 envelope，并在插件来源中独立保存同名公开字段。
  static ChatMessageRecord replaceEnvelopeExtra(
    ChatMessageRecord message,
    Map<String, Object?> value,
  ) {
    if (ChatImportSource.read(message.extra) != null) {
      return _copy(
        message,
        extra: ChatImportSource.preserve(
          message.extra,
          value,
          currentIsPublic: true,
        ),
      );
    }
    final archive = StChatArchive.message(message.id, message.extra);
    if (archive == null) {
      return _copy(message, extra: ChatImportSource.protectPublic(value));
    }
    final row = StChatMessage.fromJson(
      archive['fields']! as Map<String, Object?>,
    );
    final original = row.extra ?? const <String, Object?>{};
    if (value.containsKey(StChatArchive.key) !=
            original.containsKey(StChatArchive.key) ||
        !StChatWireValue.same(
          value[StChatArchive.key],
          original[StChatArchive.key],
        )) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    return _copy(
      message,
      extra: ChatImportSource.protectPublic({
        ...value,
        StChatArchive.key: StChatArchive.withExtraState(archive, 'object'),
      }),
    );
  }

  /// 导入来源可持久保存 envelope 的显式 null 与缺位状态。
  static ChatMessageRecord clearEnvelopeExtra(
    ChatMessageRecord message, {
    required bool removeKey,
  }) {
    if (ChatImportSource.read(message.extra) != null) {
      return _copy(
        message,
        extra: ChatImportSource.preserve(
          message.extra,
          const {},
          extraState: removeKey ? 'absent' : 'null',
          currentIsPublic: true,
        ),
      );
    }
    final archive = StChatArchive.message(message.id, message.extra);
    if (archive == null) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    return _copy(
      message,
      extra: {
        StChatArchive.key: StChatArchive.withExtraState(
          archive,
          removeKey ? 'absent' : 'null',
        ),
      },
    );
  }

  /// Internal only: restores the original user collision without exposing the
  /// archive. Callers must first prove origin with StChatArchive.message/header.
  static Map<String, Object?> envelopePayload(
    Map<String, Object?> current,
    Map<String, Object?> original,
  ) => {
    for (final entry in ChatImportSource.publicData(current).entries)
      if (entry.key != StChatArchive.key) entry.key: entry.value,
    if (original.containsKey(StChatArchive.key))
      StChatArchive.key: original[StChatArchive.key],
  };

  static ChatMessageRecord _copy(
    ChatMessageRecord message, {
    Map<String, Object?>? extra,
    List<Map<String, Object?>>? info,
  }) {
    final create = message.isOpening
        ? ChatMessageRecord.opening
        : ChatMessageRecord.new;
    return create(
      id: message.id,
      role: message.role,
      name: message.name,
      hidden: message.hidden,
      mes: message.mes,
      createdAt: message.createdAt,
      swipes: message.swipes,
      candidateIds: message.candidateIds,
      swipeId: message.swipeId,
      variables: message.variables,
      swipeInfo: info ?? message.swipeInfo,
      extra: extra ?? message.extra,
    );
  }

  @override
  String toString() => 'StChatMessageData(<redacted>)';
}
