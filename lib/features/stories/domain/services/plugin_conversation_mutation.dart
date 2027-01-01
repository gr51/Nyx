// 校验并规划通用插件会话变更，以稳定消息和候选身份一次生成完整领域候选。
import 'dart:convert';

import '../models/chat_candidate_identity.dart';
import '../models/chat_message.dart';
import '../models/chat_message_part.dart';
import '../models/chat_message_record.dart';
import '../models/chat_message_stream.dart';
import '../models/chat_opaque_data.dart';
import '../models/chat_worldbook_settings.dart';
import '../models/variable_values.dart';
import 'chat_card_structural_plan.dart';
import 'chat_message_stream_record_replacement.dart';

final class PluginConversationPlan {
  const PluginConversationPlan({
    required this.stream,
    this.worldbookSettings,
    this.structural = false,
    this.refresh,
  });

  final ChatMessageStream stream;
  final ChatWorldbookSettings? worldbookSettings;
  final bool structural;
  final String? refresh;

  bool get isMessageChange => refresh != null;
  bool get suppressesUiRefresh => refresh == 'none';
}

abstract final class PluginConversationMutation {
  static const maxBatch = 256;
  static const maxDocumentBytes = 16 * 1024 * 1024;
  static const maxTextBytes = 6 * 1024 * 1024;
  static const maxRevision = 9007199254740991;

  /// 只冻结 JSON 请求；每张变量表、候选信息和正文仍经各自真实模型校验。
  static Map<String, Object?> freeze(Map<String, Object?> input) {
    var nodes = 0;
    final active = Set<Object>.identity();
    Object? copy(Object? value, int depth) {
      if (++nodes > 262144 || depth > 32) throw StateError('limit');
      if (value is String) {
        if (value.length > maxDocumentBytes) throw StateError('limit');
        return value;
      }
      if (value == null ||
          value is bool ||
          value is int ||
          value is double && value.isFinite) {
        return value;
      }
      if (value is Map && value.keys.every((key) => key is String)) {
        if (!active.add(value)) throw StateError('invalid');
        try {
          return Map<String, Object?>.unmodifiable({
            for (final entry in value.entries)
              entry.key as String: copy(entry.value, depth + 1),
          });
        } finally {
          active.remove(value);
        }
      }
      if (value is List) {
        if (!active.add(value)) throw StateError('invalid');
        try {
          return List<Object?>.unmodifiable([
            for (final item in value) copy(item, depth + 1),
          ]);
        } finally {
          active.remove(value);
        }
      }
      throw StateError('invalid');
    }

    final result = copy(input, 0) as Map<String, Object?>;
    if (utf8.encode(jsonEncode(result)).length > maxDocumentBytes) {
      throw StateError('limit');
    }
    return result;
  }

  static Object? canonical(Object? value) {
    if (value is Map<String, Object?>) {
      final keys = value.keys.toList()..sort();
      return {for (final key in keys) key: canonical(value[key])};
    }
    if (value is List) return [for (final item in value) canonical(item)];
    return value;
  }

  static bool same(Object? left, Object? right) =>
      identical(left, right) ||
      jsonEncode(canonical(left)) == jsonEncode(canonical(right));

  static String scopeKey(Map<String, Object?> change) {
    final scope = string(change, 'scope');
    if (!const {
      'chat',
      'global',
      'character',
      'preset',
      'script',
      'extension',
      'message',
    }.contains(scope)) {
      throw StateError('invalid');
    }
    if (scope == 'script' || scope == 'extension') {
      return '$scope:${string(change, 'scopeId', max: 128)}';
    }
    if (change.containsKey('scopeId')) throw StateError('invalid');
    return scope;
  }

  static void validateVariableChange(Map<String, Object?> change) {
    keys(change, const {
      'type',
      'scope',
      'scopeId',
      'messageId',
      'swipeIndex',
      'values',
      'expectedScopeRevision',
    });
    final scope = scopeKey(change);
    VariableValues(object(change['values']));
    if (change.containsKey('expectedScopeRevision')) {
      revision(change['expectedScopeRevision']);
    }
    if (scope == 'message') {
      string(change, 'messageId', max: 160);
      if (change.containsKey('swipeIndex')) integer(change['swipeIndex']);
    } else if (change.containsKey('messageId') ||
        change.containsKey('swipeIndex')) {
      throw StateError('invalid');
    }
  }

  static PluginConversationPlan plan({
    required ChatMessageStream before,
    required Map<String, Object?> change,
    required String Function() newMessageId,
    required DateTime createdAt,
  }) {
    final type = string(change, 'type');
    final ChatMessageStream next;
    var structural = false;
    String? refresh;
    switch (type) {
      case 'variables.replace':
        validateVariableChange(change);
        final values = VariableValues(object(change['values'])).entries;
        switch (scopeKey(change)) {
          case 'chat':
            next = before.copyWith(
              chatMetadata: {...before.chatMetadata, 'variables': values},
            );
          case 'character':
            next = before.copyWith(characterVariables: values);
          case 'message':
            final id = string(change, 'messageId', max: 160);
            final index = _index(before, id);
            final old = before.messages[index];
            final swipe = change.containsKey('swipeIndex')
                ? integer(change['swipeIndex'])
                : old.swipeId;
            if (swipe < 0 || swipe >= old.swipes.length) {
              throw StateError('stale');
            }
            final updated = old.copyWith(
              variables: [
                for (var i = 0; i < old.swipes.length; i++)
                  i == swipe ? values : old.variables[i],
              ],
            );
            next = before.copyWith(
              messages: [
                for (final record in before.messages)
                  record.id == id ? updated : record,
              ],
            );
          default:
            throw StateError('unavailable');
        }
      case 'messages.patch':
        keys(change, const {'type', 'patches', 'refresh'});
        refresh = _refresh(change);
        final patches = list(change['patches'], maxBatch);
        final targets = <String>{};
        final updates = <ChatMessageRecord>[];
        for (final raw in patches) {
          final patch = object(raw);
          final id = string(patch, 'id', max: 160);
          if (!targets.add(id)) throw StateError('invalid');
          final old = before.messages[_index(before, id)];
          final updated = _patch(old, patch);
          if (old.role != updated.role &&
              (before.openingMessageId == id ||
                  before.turnLinks.any(
                    (link) =>
                        link.userMessageId == id ||
                        link.assistantMessageId == id,
                  ))) {
            // 已生成回合的角色是投影身份；换角色不能清除其生成状态来凑合法流。
            throw StateError('unavailable');
          }
          updates.add(updated);
        }
        var patched = before;
        for (final updated in updates) {
          patched = replaceChatMessageStreamRecord(patched, updated);
        }
        next = patched;
      case 'messages.create':
        keys(change, const {'type', 'messages', 'beforeId', 'refresh'});
        refresh = _refresh(change);
        if (!change.containsKey('beforeId')) throw StateError('invalid');
        final at = _boundary(before, change['beforeId']);
        final drafts = list(change['messages'], maxBatch);
        final ids = {for (final record in before.messages) record.id};
        final records = <ChatMessageRecord>[];
        for (final raw in drafts) {
          final draft = object(raw);
          keys(draft, const {
            'role',
            'text',
            'name',
            'hidden',
            'variables',
            'swipeInfo',
          });
          final id = newMessageId();
          if (!ids.add(id)) throw StateError('invalid');
          final variables = _maps(draft['variables'], 1, variables: true);
          final info = _maps(draft['swipeInfo'], 1);
          records.add(
            ChatMessageRecord(
              id: id,
              role: _role(draft['role']),
              name: string(
                draft,
                'name',
                max: ChatMessageRecord.maxNameLength,
                empty: true,
              ),
              hidden: boolean(draft['hidden']),
              mes: string(
                draft,
                'text',
                max: ChatMessageLimits.assistant,
                empty: true,
              ),
              createdAt: createdAt,
              variables: variables,
              swipeInfo: info,
            ),
          );
        }
        next = const ChatCardStructuralPlan().create(
          before,
          records,
          insertBefore: at,
        );
        structural = true;
      case 'messages.delete':
        keys(change, const {'type', 'ids', 'refresh'});
        refresh = _refresh(change);
        final ids = list(change['ids'], ChatMessageStream.maxMessages);
        final selected = <String>{};
        final indices = <int>[];
        for (final id in ids) {
          if (id is! String || !selected.add(id)) throw StateError('invalid');
          indices.add(_index(before, id));
        }
        next = const ChatCardStructuralPlan().delete(before, indices);
        structural = true;
      case 'messages.rotate':
        keys(change, const {'type', 'beginId', 'middleId', 'endId', 'refresh'});
        refresh = _refresh(change);
        if (!change.containsKey('beginId') ||
            !change.containsKey('middleId') ||
            !change.containsKey('endId')) {
          throw StateError('invalid');
        }
        next = const ChatCardStructuralPlan().rotate(
          before,
          begin: _boundary(before, change['beginId']),
          middle: _boundary(before, change['middleId']),
          end: _boundary(before, change['endId']),
        );
        structural = true;
      case 'settings.worldbook':
        keys(change, const {'type', 'values'});
        final values = object(change['values']);
        keys(values, const {
          'scanDepth',
          'characterBudget',
          'includeNames',
          'contextPercentage',
          'budgetCap',
          'maxRecursionSteps',
          'insertionStrategy',
          'useGroupScoring',
          'overflowAlert',
        });
        final settings = ChatWorldbookSettings(
          scanDepth: values['scanDepth'] == null
              ? null
              : integer(values['scanDepth']),
          characterBudget: values['characterBudget'] == null
              ? null
              : integer(values['characterBudget']),
          includeNames: values['includeNames'] == null
              ? null
              : boolean(values['includeNames']),
          contextPercentage: values['contextPercentage'] == null
              ? null
              : integer(values['contextPercentage']),
          budgetCap: values['budgetCap'] == null
              ? null
              : integer(values['budgetCap']),
          maxRecursionSteps: values['maxRecursionSteps'] == null
              ? null
              : integer(values['maxRecursionSteps']),
          insertionStrategy: values['insertionStrategy'] == null
              ? null
              : string(values, 'insertionStrategy'),
          useGroupScoring: values['useGroupScoring'] == null
              ? null
              : boolean(values['useGroupScoring']),
          overflowAlert: values['overflowAlert'] == null
              ? null
              : boolean(values['overflowAlert']),
        );
        return PluginConversationPlan(
          stream: before,
          worldbookSettings: settings,
        );
      default:
        throw StateError('invalid');
    }
    var bytes = 0;
    for (final record in next.messages) {
      for (final text in record.swipes) {
        bytes += utf8.encode(text).length;
        if (bytes > maxTextBytes) throw StateError('limit');
      }
    }
    return PluginConversationPlan(
      stream: next,
      structural: structural,
      refresh: refresh,
    );
  }

  static ChatMessageRecord _patch(
    ChatMessageRecord old,
    Map<String, Object?> patch,
  ) {
    keys(patch, const {
      'id',
      'name',
      'role',
      'hidden',
      'text',
      'data',
      'info',
      'swipeIndex',
      'swipes',
      'variables',
      'swipeInfo',
    });
    final role = patch.containsKey('role') ? _role(patch['role']) : old.role;
    final name = patch.containsKey('name')
        ? string(
            patch,
            'name',
            max: ChatMessageRecord.maxNameLength,
            empty: true,
          )
        : old.name;
    final hidden = patch.containsKey('hidden')
        ? boolean(patch['hidden'])
        : old.hidden;
    final swipes = patch.containsKey('swipes')
        ? [
            for (final text in list(
              patch['swipes'],
              ChatMessageRecord.maxSwipes,
            ))
              if (text is String) text else throw StateError('invalid'),
          ]
        : [...old.swipes];
    final selected = patch.containsKey('swipeIndex')
        ? integer(patch['swipeIndex'])
        : old.swipeId;
    if (swipes.isEmpty || selected < 0 || selected >= swipes.length) {
      throw StateError('stale');
    }
    if (swipes.length < old.swipes.length &&
        (!patch.containsKey('variables') || !patch.containsKey('swipeInfo'))) {
      throw StateError('invalid');
    }
    if (patch.containsKey('text')) {
      final text = string(
        patch,
        'text',
        max: ChatMessageLimits.assistant,
        empty: true,
      );
      if (patch.containsKey('swipes') && swipes[selected] != text) {
        throw StateError('invalid');
      }
      swipes[selected] = text;
    }
    final variables = patch.containsKey('variables')
        ? _maps(patch['variables'], swipes.length, variables: true)
        : <Map<String, Object?>>[
            for (var i = 0; i < swipes.length; i++)
              i < old.variables.length ? old.variables[i] : const {},
          ];
    final info = patch.containsKey('swipeInfo')
        ? _maps(patch['swipeInfo'], swipes.length)
        : <Map<String, Object?>>[
            for (var i = 0; i < swipes.length; i++)
              i < old.swipeInfo.length ? old.swipeInfo[i] : const {},
          ];
    if (patch.containsKey('data')) {
      final data = VariableValues(object(patch['data'])).entries;
      if (patch.containsKey('variables') && !same(variables[selected], data)) {
        throw StateError('invalid');
      }
      variables[selected] = data;
    }
    if (patch.containsKey('info')) {
      final value = ChatOpaqueData.freeze(object(patch['info']));
      if (patch.containsKey('swipeInfo') && !same(info[selected], value)) {
        throw StateError('invalid');
      }
      info[selected] = value;
    }
    final replace = patch.containsKey('swipes') && !same(swipes, old.swipes);
    final candidateIds = ChatCandidateIdentity.forSlotUpdate(
      old.candidateIds,
      swipes.length,
      replaceAll: replace,
    );
    if (old.isOpening) {
      if (role != ChatMessageRole.assistant ||
          swipes.any((text) => text.length > ChatMessageLimits.opening)) {
        throw StateError('invalid');
      }
      return ChatMessageRecord.opening(
        id: old.id,
        role: role,
        name: name,
        hidden: hidden,
        mes: swipes[selected],
        createdAt: old.createdAt,
        swipes: swipes,
        candidateIds: candidateIds,
        swipeId: selected,
        variables: variables,
        swipeInfo: info,
        extra: old.extra,
      );
    }
    return ChatMessageRecord(
      id: old.id,
      role: role,
      name: name,
      hidden: hidden,
      mes: swipes[selected],
      createdAt: old.createdAt,
      swipes: swipes,
      candidateIds: candidateIds,
      swipeId: selected,
      variables: variables,
      swipeInfo: info,
      extra: old.extra,
    );
  }

  static List<Map<String, Object?>> _maps(
    Object? raw,
    int length, {
    bool variables = false,
  }) {
    final values = list(raw, length);
    if (values.length != length) throw StateError('invalid');
    return [
      for (final value in values)
        variables
            ? VariableValues(object(value)).entries
            : ChatOpaqueData.freeze(object(value)),
    ];
  }

  static String _refresh(Map<String, Object?> change) {
    if (!change.containsKey('refresh')) return 'affected';
    final value = change['refresh'];
    if (value is! String ||
        !const {'none', 'affected', 'all'}.contains(value)) {
      throw StateError('invalid');
    }
    return value;
  }

  static int _index(ChatMessageStream stream, String id) {
    final index = stream.indexOfId(id);
    if (index < 0) throw StateError('stale');
    return index;
  }

  static int _boundary(ChatMessageStream stream, Object? id) => id == null
      ? stream.messages.length
      : id is String
      ? _index(stream, id)
      : throw StateError('invalid');

  static ChatMessageRole _role(Object? value) => switch (value) {
    'user' => ChatMessageRole.user,
    'assistant' => ChatMessageRole.assistant,
    'system' => ChatMessageRole.system,
    _ => throw StateError('invalid'),
  };

  static Map<String, Object?> object(Object? value) =>
      value is Map<String, Object?> ? value : throw StateError('invalid');

  static List<Object?> list(Object? value, int max) {
    if (value is! List<Object?>) throw StateError('invalid');
    if (value.length > max) throw StateError('limit');
    return value;
  }

  static void keys(Map<String, Object?> value, Set<String> allowed) {
    if (value.keys.any((key) => !allowed.contains(key))) {
      throw StateError('invalid');
    }
  }

  static String string(
    Map<String, Object?> value,
    String key, {
    int max = 160,
    bool empty = false,
  }) {
    final item = value[key];
    if (item is! String ||
        (!empty && item.isEmpty) ||
        item.length > max ||
        item.contains('\u0000')) {
      throw StateError('invalid');
    }
    return item;
  }

  static bool boolean(Object? value) =>
      value is bool ? value : throw StateError('invalid');
  static int integer(Object? value) =>
      value is int ? value : throw StateError('invalid');
  static int revision(Object? value) {
    final result = integer(value);
    if (result < 0 || result > maxRevision) throw StateError('invalid');
    return result;
  }
}
