// 在内存中完整规划消息增删改和旋转，保留稳定身份并在宿主投影成功后才生成提交。
import 'dart:convert';

import '../models/chat_candidate_identity.dart';
import '../models/chat_message.dart';
import '../models/chat_message_record.dart';
import '../models/chat_message_stream.dart';
import '../models/chat_message_visibility.dart';
import '../models/chat_opaque_data.dart';
import '../models/chat_session_failure.dart';
import 'message_api_failure.dart';
import 'message_api_host_port.dart';
import 'message_api_patch.dart';
import 'message_api_query.dart';
import 'message_api_view_source.dart';

final class MessageApiPlan {
  const MessageApiPlan({
    required this.before,
    required this.after,
    required this.afterViewSource,
    required this.changed,
  });

  final ChatMessageStream before;
  final ChatMessageStream after;
  final MessageApiViewSource afterViewSource;
  final bool changed;
}

final class MessageApiPlanner {
  const MessageApiPlanner({required this.projection});

  static const maxBatch = 256;
  static const maxTextBytes = 6 * 1024 * 1024;
  final MessageApiProjectionPort projection;

  /// 在同一不可变快照内解析稳定 ID；补丁中的数组下标在此入口不参与定位。
  MessageApiPlan setByStableId(
    ChatMessageStream before,
    Map<String, MessageApiPatch> patches, {
    required MessageApiViewSource viewSource,
  }) {
    _batch(patches.length);
    viewSource.check(before);
    return set(before, [
      for (final entry in patches.entries)
        _retarget(entry.value, _stableIndex(before, entry.key)),
    ], viewSource: viewSource);
  }

  MessageApiPlan deleteByStableId(
    ChatMessageStream before,
    List<String> ids, {
    required MessageApiViewSource viewSource,
  }) {
    _batch(ids.length, limit: ChatMessageStream.maxMessages);
    viewSource.check(before);
    return delete(before, [
      for (final id in ids) _stableIndex(before, id),
    ], viewSource: viewSource);
  }

  static int _stableIndex(ChatMessageStream stream, String id) {
    final index = stream.indexOfId(id);
    if (index < 0) messageApiFail(MessageApiError.stale);
    return index;
  }

  static MessageApiPatch _retarget(MessageApiPatch patch, int index) =>
      MessageApiPatch(
        messageId: index,
        role: patch.role,
        name: patch.name,
        hidden: patch.hidden,
        message: patch.message,
        createdAt: patch.createdAt,
        swipes: patch.swipes,
        swipeId: patch.swipeId,
        variables: patch.variables,
        swipesData: patch.swipesData,
        swipeInfo: patch.swipeInfo,
        extra: patch.extra,
      );

  MessageApiPlan set(
    ChatMessageStream before,
    List<MessageApiPatch> patches, {
    required MessageApiViewSource viewSource,
  }) => _boundary(() {
    _batch(patches.length);
    viewSource.check(before);
    final next = [...before.messages];
    final metadata = {...viewSource.byStableId};
    final targets = <int>{};
    for (final patch in patches) {
      final index = messageApiIndex(patch.messageId, before.messages.length);
      if (!targets.add(index)) {
        messageApiFail(MessageApiError.invalid);
      }
      final old = before.messages[index];
      final (record, view) = _patch(old, metadata[old.id]!, patch);
      next[index] = record;
      metadata[record.id] = view;
    }
    return _finish(
      before,
      next,
      viewSource,
      MessageApiViewSource(metadata, completeCandidateSet: true),
    );
  });

  MessageApiPlan create(
    ChatMessageStream before,
    List<MessageApiDraft> drafts, {
    required MessageApiViewSource viewSource,
    required int insertBefore,
    required String Function(int index) newId,
    required DateTime createdAt,
    required String userName,
    required String assistantName,
  }) => _boundary(() {
    _batch(drafts.length);
    viewSource.check(before);
    final insertion = messageApiIndex(
      insertBefore,
      before.messages.length,
      allowEnd: true,
    );
    if (before.messages.length + drafts.length >
        ChatMessageStream.maxMessages) {
      messageApiFail(MessageApiError.limit);
    }
    final ids = {for (final message in before.messages) message.id};
    final added = <ChatMessageRecord>[];
    final metadata = {...viewSource.byStableId};
    for (final (index, draft) in drafts.indexed) {
      final id = newId(index);
      if (!ids.add(id)) {
        messageApiFail(MessageApiError.invalid);
      }
      final patch = draft.patch;
      if (patch.role != null && patch.role != draft.role) {
        messageApiFail(MessageApiError.invalid);
      }
      final selected = patch.swipeId ?? 0;
      final swipes = patch.swipes;
      if (swipes != null && swipes.length > ChatMessageRecord.maxSwipes) {
        messageApiFail(MessageApiError.limit);
      }
      if (swipes != null && (selected < 0 || selected >= swipes.length)) {
        messageApiFail(MessageApiError.stale);
      }
      final text = patch.message ?? (swipes == null ? '' : swipes[selected]);
      final seed = ChatMessageRecord(
        id: id,
        role: draft.role,
        name: switch (draft.role) {
          ChatMessageRole.user => userName,
          ChatMessageRole.assistant => assistantName,
          ChatMessageRole.system => 'system',
        },
        hidden: false,
        mes: text,
        createdAt: createdAt,
      );
      final (record, view) = _patch(
        seed,
        MessageApiViewMetadata(
          envelopeExtra: const {},
          swipeInfoPresence: const [MessageApiSwipeInfoPresence.absent],
        ),
        patch,
        role: draft.role,
      );
      added.add(record);
      metadata[id] = view;
    }
    return _finish(
      before,
      [
        ...before.messages.take(insertion),
        ...added,
        ...before.messages.skip(insertion),
      ],
      viewSource,
      MessageApiViewSource(metadata, completeCandidateSet: true),
    );
  });

  MessageApiPlan delete(
    ChatMessageStream before,
    List<int> messageIds, {
    required MessageApiViewSource viewSource,
  }) => _boundary(() {
    _batch(messageIds.length, limit: ChatMessageStream.maxMessages);
    viewSource.check(before);
    final indices = <int>{};
    for (final id in messageIds) {
      if (!indices.add(messageApiIndex(id, before.messages.length))) {
        messageApiFail(MessageApiError.invalid);
      }
    }
    final next = [
      for (final (index, message) in before.messages.indexed)
        if (!indices.contains(index)) message,
    ];
    return _finish(
      before,
      next,
      viewSource,
      MessageApiViewSource({
        for (final record in next) record.id: viewSource.byStableId[record.id]!,
      }, completeCandidateSet: true),
    );
  });

  /// std::rotate semantics: [begin,middle) moves after [middle,end), end excluded.
  MessageApiPlan rotate(
    ChatMessageStream before, {
    required MessageApiViewSource viewSource,
    required int begin,
    required int middle,
    required int end,
  }) => _boundary(() {
    viewSource.check(before);
    final count = before.messages.length;
    final first = messageApiIndex(begin, count, allowEnd: true);
    final pivot = messageApiIndex(middle, count, allowEnd: true);
    final last = messageApiIndex(end, count, allowEnd: true);
    if (first > pivot || pivot > last) {
      messageApiFail(MessageApiError.invalid);
    }
    final source = before.messages;
    return _finish(
      before,
      [
        ...source.take(first),
        ...source.sublist(pivot, last),
        ...source.sublist(first, pivot),
        ...source.skip(last),
      ],
      viewSource,
      viewSource,
    );
  });

  (ChatMessageRecord, MessageApiViewMetadata) _patch(
    ChatMessageRecord old,
    MessageApiViewMetadata metadata,
    MessageApiPatch patch, {
    ChatMessageRole? role,
  }) {
    final swipes = [...(patch.swipes ?? old.swipes)];
    if (swipes.length > ChatMessageRecord.maxSwipes) {
      messageApiFail(MessageApiError.limit);
    }
    final selected = patch.swipeId ?? old.swipeId;
    if (swipes.isEmpty || selected < 0 || selected >= swipes.length) {
      messageApiFail(MessageApiError.stale);
    }
    final text = patch.message;
    if (text != null) {
      if (patch.swipes != null && swipes[selected] != text) {
        messageApiFail(MessageApiError.invalid);
      }
      swipes[selected] = text;
    }
    final suppliedData = patch.swipesData;
    final suppliedInfo = patch.swipeInfo;
    // Removing candidates cannot guess which old candidate's metadata survived.
    // Require both aligned arrays; a missing/deleted selected index is stale.
    if (swipes.length < old.swipes.length &&
        (suppliedData == null || suppliedInfo == null)) {
      messageApiFail(MessageApiError.invalid);
    }
    if ((suppliedData != null && suppliedData.length != swipes.length) ||
        (suppliedInfo != null && suppliedInfo.length != swipes.length)) {
      messageApiFail(MessageApiError.invalid);
    }
    final variables = <Map<String, Object?>>[
      for (var index = 0; index < swipes.length; index++)
        suppliedData != null
            ? suppliedData[index]
            : index < old.variables.length
            ? old.variables[index]
            : const {},
    ];
    final info = <Map<String, Object?>>[
      for (var index = 0; index < swipes.length; index++)
        suppliedInfo != null
            ? suppliedInfo[index] ?? const {}
            : index < old.swipeInfo.length
            ? old.swipeInfo[index]
            : const {},
    ];
    final presence = [
      for (var index = 0; index < swipes.length; index++)
        if (suppliedInfo != null)
          suppliedInfo[index] == null
              ? MessageApiSwipeInfoPresence.explicitNull
              : MessageApiSwipeInfoPresence.value
        else if (index < metadata.swipeInfoPresence.length)
          metadata.swipeInfoPresence[index]
        else
          MessageApiSwipeInfoPresence.absent,
    ];
    final selectedVariables = patch.variables;
    if (selectedVariables != null) {
      if (suppliedData != null &&
          !_same(suppliedData[selected], selectedVariables)) {
        messageApiFail(MessageApiError.invalid);
      }
      variables[selected] = selectedVariables;
    }
    final selectedExtra = patch.extra;
    if (selectedExtra != null &&
        suppliedInfo != null &&
        !_same(suppliedInfo[selected], selectedExtra)) {
      messageApiFail(MessageApiError.invalid);
    }
    if (selectedExtra != null) {
      info[selected] = selectedExtra;
      presence[selected] = MessageApiSwipeInfoPresence.value;
    }
    final roleChange = role ?? patch.role;
    final effective = presence[selected] == MessageApiSwipeInfoPresence.value
        ? info[selected]
        : metadata.envelopeExtra;
    if (roleChange == ChatMessageRole.system &&
        effective['type'] != 'narrator') {
      info[selected] = {...effective, 'type': 'narrator'};
      presence[selected] = MessageApiSwipeInfoPresence.value;
    } else if (roleChange == ChatMessageRole.assistant &&
        effective['type'] == 'narrator') {
      info[selected] = {...effective}..remove('type');
      presence[selected] = MessageApiSwipeInfoPresence.value;
    }
    final storedRole = roleChange ?? old.role;
    final publicRole = messageApiPublicRole(
      storedRole,
      presence[selected] == MessageApiSwipeInfoPresence.value
          ? info[selected]
          : metadata.envelopeExtra,
    );
    final resultRole =
        roleChange == null && publicRole == metadata.publicRole(old)
        ? old.role
        : publicRole;
    final result = ChatMessageRecord(
      id: old.id,
      role: resultRole,
      name: patch.name ?? old.name,
      hidden: patch.hidden ?? old.hidden,
      mes: swipes[selected],
      swipes: swipes,
      candidateIds: ChatCandidateIdentity.forSlotUpdate(
        old.candidateIds,
        swipes.length,
        replaceAll: patch.swipes != null && !_same(patch.swipes, old.swipes),
      ),
      swipeId: selected,
      createdAt: patch.createdAt ?? old.createdAt,
      variables: variables,
      swipeInfo: info,
      extra: old.extra,
    );
    final view = _same(presence, metadata.swipeInfoPresence)
        ? metadata
        : MessageApiViewMetadata(
            envelopeExtra: metadata.envelopeExtra,
            swipeInfoPresence: presence,
          );
    if (result.role == old.role &&
        result.name == old.name &&
        result.hidden == old.hidden &&
        result.createdAt == old.createdAt &&
        result.swipeId == old.swipeId &&
        _same(result.swipes, old.swipes) &&
        _same(result.candidateIds, old.candidateIds) &&
        _sameMaps(result.variables, old.variables) &&
        _sameMaps(result.swipeInfo, old.swipeInfo)) {
      return (old, view);
    }
    return (result, view);
  }

  MessageApiPlan _finish(
    ChatMessageStream before,
    List<ChatMessageRecord> next,
    MessageApiViewSource beforeView,
    MessageApiViewSource afterView,
  ) {
    final sameRecords =
        next.length == before.messages.length &&
        next.indexed.every(
          (entry) => identical(entry.$2, before.messages[entry.$1]),
        );
    if (sameRecords) {
      afterView.check(before);
      final samePresence = next.every(
        (record) => identical(
          beforeView.byStableId[record.id],
          afterView.byStableId[record.id],
        ),
      );
      return MessageApiPlan(
        before: before,
        after: before,
        afterViewSource: samePresence ? beforeView : afterView,
        changed: !samePresence,
      );
    }
    if (next.length > ChatMessageStream.maxMessages) {
      messageApiFail(MessageApiError.limit);
    }
    final ids = <String>{};
    var textBytes = 0;
    for (final message in next) {
      if (!ids.add(message.id)) {
        messageApiFail(MessageApiError.invalid);
      }
      for (final text in message.swipes) {
        textBytes += utf8.encode(text).length;
        if (textBytes > maxTextBytes) {
          messageApiFail(MessageApiError.limit);
        }
      }
    }
    ChatOpaqueData.checkTotal(
      [
        before.characterVariables,
        for (final message in next) ...[
          ...message.variables,
          ...message.swipeInfo,
        ],
        ...afterView.byStableId.values.map(
          (metadata) => metadata.envelopeExtra,
        ),
      ],
      sourceValues: [
        before.chatMetadata,
        for (final message in next) message.extra,
      ],
    );
    final records = List<ChatMessageRecord>.unmodifiable(next);
    final after = projection.rebuild(before: before, messages: records);
    if (after.messages.length != records.length ||
        !_same(after.chatMetadata, before.chatMetadata) ||
        !_same(after.characterVariables, before.characterVariables)) {
      messageApiFail(MessageApiError.invalid);
    }
    for (var index = 0; index < records.length; index++) {
      // Projection owns links, not record contents or stream ordering.
      if (!identical(after.messages[index], records[index])) {
        messageApiFail(MessageApiError.invalid);
      }
    }
    _checkLinks(before, after);
    afterView.check(after);
    return MessageApiPlan(
      before: before,
      after: after,
      afterViewSource: afterView,
      changed: true,
    );
  }

  static void _checkLinks(ChatMessageStream before, ChatMessageStream after) {
    final ids = {for (final record in after.messages) record.id};
    final links = {for (final link in after.turnLinks) link.state.id: link};
    // Reordering must not be made constructible by dropping existing UI pairs
    // or attaching their generation state to different stable messages.
    for (final old in before.turnLinks) {
      final assistantExists = ids.contains(old.assistantMessageId);
      if (old.userMessageId != null &&
          ids.contains(old.userMessageId) != assistantExists) {
        messageApiFail(MessageApiError.unavailable);
      }
      if (assistantExists) {
        final next = links[old.state.id];
        if (next == null ||
            next.userMessageId != old.userMessageId ||
            next.assistantMessageId != old.assistantMessageId) {
          messageApiFail(MessageApiError.unavailable);
        }
      }
    }
    final oldOpening = before.opening;
    final expectedOpeningId = oldOpening != null && ids.contains(oldOpening.id)
        ? oldOpening.id
        : null;
    if (after.openingMessageId != expectedOpeningId) {
      messageApiFail(MessageApiError.unavailable);
    }
    if (oldOpening != null && expectedOpeningId != null) {
      final hidden = after.opening!.hidden;
      final expectedVisibility = hidden == oldOpening.hidden
          ? before.openingVisibility
          : hidden
          ? ChatMessageVisibility.hidden
          : ChatMessageVisibility.visible;
      if (after.openingVisibility != expectedVisibility) {
        messageApiFail(MessageApiError.unavailable);
      }
    }
  }

  static void _batch(int count, {int limit = maxBatch}) {
    if (count > limit) {
      messageApiFail(MessageApiError.limit);
    }
  }

  static T _boundary<T>(T Function() action) {
    try {
      return action();
    } on ChatSessionFailure catch (failure) {
      messageApiFail(
        failure.kind == ChatSessionFailureKind.tooLarge
            ? MessageApiError.limit
            : MessageApiError.invalid,
      );
    }
  }
}

bool _sameMaps(
  List<Map<String, Object?>> left,
  List<Map<String, Object?>> right,
) =>
    left.length == right.length &&
    left.indexed.every((item) => _same(item.$2, right[item.$1]));

// Inputs have already passed the shared opaque/variable validators. This
// comparison is still bounded and does not define another JSON input boundary.
bool _same(Object? left, Object? right) {
  var nodes = 0;
  bool compare(Object? a, Object? b, int depth) {
    if (++nodes > ChatOpaqueData.maxNodes || depth > ChatOpaqueData.maxDepth) {
      messageApiFail(MessageApiError.limit);
    }
    if (identical(a, b)) {
      return true;
    }
    if (a is Map<String, Object?> && b is Map<String, Object?>) {
      return a.length == b.length &&
          a.keys.every(
            (key) => b.containsKey(key) && compare(a[key], b[key], depth + 1),
          );
    }
    if (a is List && b is List) {
      return a.length == b.length &&
          [
            for (var index = 0; index < a.length; index++)
              compare(a[index], b[index], depth + 1),
          ].every((value) => value);
    }
    return a == b;
  }

  return compare(left, right, 0);
}
