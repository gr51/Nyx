// 解析回复正文中的 <nyx-phone>…</nyx-phone> JSON 块，有界地产出小手机动作，格式错误的块静默跳过。
import 'dart:convert';

import '../models/phone_action.dart';
import '../models/phone_state.dart';
import 'phone_state_codec.dart';

abstract final class PhoneProtocolParser {
  static const tag = 'nyx-phone';
  static const maxBlocks = 8;
  static const maxActions = 16;
  static const maxBlockLength = 8 * 1024;

  static final pattern = RegExp('<$tag>([\\s\\S]*?)</$tag>');

  static bool contains(String text) => text.contains('<$tag>');

  /// 每个块可以是单个动作对象、动作数组，或 {"actions":[…]}。
  static List<PhoneAction> parse(String text) {
    if (!contains(text)) return const [];
    final actions = <PhoneAction>[];
    for (final match in pattern.allMatches(text).take(maxBlocks)) {
      final body = _unfence(match[1]!.trim());
      if (body.isEmpty || body.length > maxBlockLength) continue;
      final Object? decoded;
      try {
        decoded = jsonDecode(body);
      } on FormatException {
        continue;
      }
      final items = switch (decoded) {
        final List<Object?> list => list,
        {'actions': final List<Object?> list} => list,
        final Map<Object?, Object?> map => [map],
        _ => const <Object?>[],
      };
      for (final item in items.whereType<Map<Object?, Object?>>()) {
        if (actions.length >= maxActions) return actions;
        final action = _action(item);
        if (action != null) actions.add(action);
      }
    }
    return actions;
  }

  /// 去掉协议块后的正文，供需要展示纯叙事文本的调用方使用。
  static String strip(String text) =>
      contains(text) ? text.replaceAll(pattern, '').trim() : text;

  static String _unfence(String body) {
    if (!body.startsWith('```')) return body;
    final start = body.indexOf('\n');
    final end = body.lastIndexOf('```');
    return start < 0 || end <= start ? body : body.substring(start + 1, end).trim();
  }

  static String? _string(Object? value, int limit) {
    if (value is! String) return null;
    final text = PhoneStateCodec.clean(value, limit);
    return text.isEmpty ? null : text;
  }

  static PhoneAction? _action(Map<Object?, Object?> json) {
    switch (json['action'] ?? json['type']) {
      case 'message':
        final contact = _string(json['from'] ?? json['contact'], PhoneLimits.nameLength);
        final text = _string(json['text'], PhoneLimits.textLength);
        if (contact == null || text == null) return null;
        return PhoneMessageAction(contact: contact, text: text);
      case 'moment':
        final author = _string(json['author'] ?? json['from'], PhoneLimits.nameLength);
        if (author == null) return null;
        final comments = <PhoneMomentComment>[
          for (final item in (json['comments'] is List ? json['comments'] as List : const [])
              .whereType<Map<Object?, Object?>>()
              .take(PhoneLimits.commentsPerMoment))
            if ((_string(item['author'], PhoneLimits.nameLength), _string(item['text'], PhoneLimits.textLength))
                case (final String a, final String t))
              PhoneMomentComment(author: a, text: t),
        ];
        final text = _string(json['text'], PhoneLimits.textLength);
        final replyTo = json['reply_to'] ?? json['replyTo'];
        final target = PhoneStateCodec.validId(replyTo) ? replyTo as String : null;
        if (text == null && (target == null || comments.isEmpty)) return null;
        return PhoneMomentAction(author: author, text: text, replyTo: target, comments: comments);
      case 'contact_update':
        final contact = _string(json['contact'] ?? json['id'] ?? json['name'], PhoneLimits.nameLength);
        if (contact == null) return null;
        final online = switch (json['online'] ?? json['status']) {
          true || 'online' => true,
          false || 'offline' => false,
          _ => null,
        };
        return PhoneContactUpdateAction(
          contact: contact,
          name: _string(json['rename'] ?? (json['contact'] != null ? json['name'] : null), PhoneLimits.nameLength),
          note: _string(json['note'], PhoneLimits.noteLength),
          online: online,
        );
      case 'note':
        final text = _string(json['text'], PhoneLimits.textLength);
        if (text == null) return null;
        return PhoneNoteAction(
          title: _string(json['title'], PhoneLimits.nameLength) ?? '',
          text: text,
          photo: json['kind'] == 'photo',
        );
    }
    return null;
  }
}
