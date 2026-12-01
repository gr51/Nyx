// 映射有界 TH 消息参数和公开视图，隔离候选信息、稳定身份和内部归档。
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_failure.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_patch.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_planner.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_query.dart';
import 'package:nyx/features/stories/domain/services/message_api/message_api_view_source.dart';
import 'tavern_protocol.dart';

abstract final class MessageApiMapper {
  static const _maxIndex = 9007199254740991;
  static const _patchKeys = {
    'message_id', 'role', 'name', 'is_hidden', 'hidden', 'message', 'mes',
    'send_date', 'swipes', 'swipe_id', 'variables', 'data', 'swipes_data',
    'swipes_info', 'swipe_info', 'extra',
  };

  static MessageApiQuery query(Map<String, Object?> params) {
    allowed(params, const {'range', 'options'});
    final options = params.containsKey('options')
        ? object(params['options']) : const <String, Object?>{};
    allowed(options, const {'role', 'hide_state', 'include_swipes'});
    final role = options.containsKey('role') ? options['role'] : 'all';
    final hide = options.containsKey('hide_state') ? options['hide_state'] : 'all';
    final include = options.containsKey('include_swipes') ? options['include_swipes'] : false;
    if (params.containsKey('range') && params['range'] == null) {
      _invalid();
    }
    if (include is! bool) {
      _invalid();
    }
    return MessageApiQuery(
      range: range(params['range'] ?? '0--1', allowLastMacro: true),
      role: role == 'all' ? null : readRole(role),
      hideState: switch (hide) {
        'all' => MessageApiHideState.all,
        'hidden' => MessageApiHideState.hidden,
        'unhidden' => MessageApiHideState.unhidden,
        _ => _invalid(),
      },
      includeSwipes: include,
    );
  }

  static MessageApiRange range(Object value, {bool allowLastMacro = false}) {
    if (value is int) {
      return MessageApiRange.single(integer(value));
    }
    if (value is! String || value.length > 64) {
      _invalid();
    }
    const macro = MessageApiRange.lastMessageIdMacro;
    if (allowLastMacro && value == macro) {
      return const MessageApiRange.single(null, last: true);
    }
    if (RegExp(r'^-?\d+$').stringMatch(value) == value) {
      return MessageApiRange.single(integerString(value));
    }
    final endpoint = allowLastMacro ? '-?\\d+|${RegExp.escape(macro)}' : r'-?\d+';
    final match = RegExp('^($endpoint)?-($endpoint)?\$').firstMatch(value);
    if (match == null || match.end != value.length) {
      _invalid();
    }
    final start = match[1];
    final end = match[2];
    return MessageApiRange.between(
      start == null || start == macro ? null : integerString(start),
      end == null || end == macro ? null : integerString(end),
      startIsLast: start == macro,
      endIsLast: end == macro,
    );
  }

  static List<MessageApiPatch> patches(Object? raw) => [
    for (final item in list(raw, MessageApiPlanner.maxBatch)) patch(object(item)),
  ];

  static List<MessageApiDraft> drafts(Object? raw) => [
    for (final item in list(raw, MessageApiPlanner.maxBatch)) _draft(object(item)),
  ];

  static MessageApiDraft _draft(Map<String, Object?> input) {
    if (input.containsKey('message_id') ||
        (!input.containsKey('message') && !input.containsKey('mes') && !input.containsKey('swipes'))) {
      _invalid();
    }
    return MessageApiDraft(role: readRole(input['role']), patch: patch(input, creation: true));
  }

  static MessageApiPatch patch(Map<String, Object?> input, {bool creation = false}) {
    // No top-level input can address document-owned data. A name inside a
    // public extra map is just candidate data, even if also used by storage.
    allowed(input, _patchKeys);
    final role = input.containsKey('role') ? readRole(input['role']) : null;
    final info = alias(input, 'swipes_info', 'swipe_info');
    return MessageApiPatch(
      messageId: creation ? 0 : integer(input['message_id']),
      role: role,
      name: input.containsKey('name') ? text(input['name'], ChatMessageRecord.maxNameLength) : null,
      hidden: _optionalBool(alias(input, 'is_hidden', 'hidden')),
      message: _optionalText(alias(input, 'message', 'mes')),
      createdAt: input.containsKey('send_date') ? date(input['send_date']) : null,
      swipes: input.containsKey('swipes') ? [
        for (final value in list(input['swipes'], MessageApiPatch.maxSwipes)) text(value, 65536),
      ] : null,
      swipeId: input.containsKey('swipe_id') ? integer(input['swipe_id']) : null,
      variables: input.containsKey('variables') || input.containsKey('data')
          ? object(alias(input, 'variables', 'data')) : null,
      swipesData: input.containsKey('swipes_data') ? _maps(input['swipes_data']) : null,
      swipeInfo: info == null ? null : [
        for (final value in list(info, MessageApiPatch.maxSwipes))
          value == null ? null : object(value),
      ],
      extra: input.containsKey('extra') ? object(input['extra']) : null,
    );
  }

  static List<int> deletionIds(Object? raw, int count) {
    if (raw is List) {
      return [for (final value in list(raw, ChatMessageStream.maxMessages)) integer(value)];
    }
    if (raw == null) {
      _invalid();
    }
    // Mutation ranges are strict: do not silently clamp stale endpoints.
    final selected = range(raw);
    final first = selected.start;
    final last = selected.end;
    if (count == 0 && first == 0 && last == -1) {
      return const [];
    }
    if (first != null) {
      messageApiIndex(first, count);
    }
    if (last != null) {
      messageApiIndex(last, count);
    }
    if (first != null && last != null &&
        MessageApiRange.resolve(first, count) > MessageApiRange.resolve(last, count)) {
      _invalid();
    }
    return selected.indices(count);
  }

  static Map<String, Object?> view(int index, ChatMessageRecord record,
      MessageApiViewMetadata metadata, {required bool includeSwipes}) => {
    'message_id': index,
    'role': metadata.publicRole(record).name,
    'name': record.name,
    'is_hidden': record.hidden,
    if (includeSwipes) ...{
      'swipe_id': record.swipeId,
      'swipes': record.swipes,
      'swipes_data': record.variables,
      // The public type declares maps at every position. This normalized view
      // does not encode source presence. Supplying it in a patch explicitly
      // replaces those slots with values; merely reading never changes source.
      'swipes_info': record.swipeInfo,
    } else ...{
      'message': record.mes,
      'data': record.selectedVariables,
      'extra': metadata.extraAt(record, record.swipeId),
    },
  };

  /// Confirmed mirror input for the JS facade. This is an internal DTO; both
  /// public overloads are projected explicitly, never by spreading a record.
  static Map<String, Object?> mirror(int index, ChatMessageRecord record,
      MessageApiViewMetadata metadata) => {
    ...view(index, record, metadata, includeSwipes: false),
    ...view(index, record, metadata, includeSwipes: true),
  };

  static void refreshOptions(Object? raw, {bool insertion = false}) {
    final options = object(raw);
    allowed(options, {'refresh', if (insertion) ...['insert_before', 'insert_at']});
    if (options.containsKey('refresh') &&
        !const {'none', 'affected', 'all'}.contains(options['refresh'])) {
      _invalid();
    }
  }

  static int insertionIndex(Map<String, Object?> options, int count) {
    final position = alias(options, 'insert_before', 'insert_at');
    return position == null || position == 'end' ? count : integer(position);
  }

  static ChatMessageRole readRole(Object? value) => switch (value) {
    'user' => ChatMessageRole.user,
    'assistant' => ChatMessageRole.assistant,
    'system' || 'narrator' => ChatMessageRole.system,
    _ => _invalid(),
  };

  static DateTime date(Object? value) {
    if (value is! String ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}(\d{3})?Z$').hasMatch(value)) {
      _invalid();
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null || parsed.toUtc().toIso8601String() != value) {
      _invalid();
    }
    return parsed;
  }

  static Map<String, Object?> object(Object? value) {
    if (value is! Map<String, Object?>) {
      _invalid();
    }
    return value;
  }

  static List<Object?> list(Object? value, int max) {
    if (value is! List<Object?>) {
      _invalid();
    }
    if (value.length > max) {
      messageApiFail(MessageApiError.limit);
    }
    return value;
  }

  static int integer(Object? value) {
    if (value is! int || value < -_maxIndex || value > _maxIndex) {
      _invalid();
    }
    return value;
  }

  static int integerString(String value) => integer(int.tryParse(value));

  static String text(Object? value, int max) {
    if (value is! String) {
      _invalid();
    }
    if (value.length > max) {
      messageApiFail(MessageApiError.limit);
    }
    return value;
  }

  static void allowed(Map<String, Object?> value, Set<String> names) {
    if (value.keys.any((key) => !names.contains(key))) {
      _invalid();
    }
  }

  static Object? alias(Map<String, Object?> input, String first, String second) {
    if (input.containsKey(first) && input.containsKey(second) &&
        TavernProtocol.encode(input[first]) != TavernProtocol.encode(input[second])) {
      _invalid();
    }
    final result = input.containsKey(first) ? input[first] : input[second];
    if ((input.containsKey(first) || input.containsKey(second)) && result == null) {
      _invalid();
    }
    return result;
  }

  static bool? _optionalBool(Object? value) {
    if (value == null || value is bool) {
      return value as bool?;
    }
    _invalid();
  }

  static String? _optionalText(Object? value) => value == null ? null : text(value, 65536);
  static List<Map<String, Object?>> _maps(Object? raw) => [
    for (final value in list(raw, MessageApiPatch.maxSwipes)) object(value),
  ];
  static Never _invalid() => messageApiFail(MessageApiError.invalid);
}
