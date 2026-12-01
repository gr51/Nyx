// 小手机状态的严格编解码：逐项校验并截断到容量上限，损坏数据降级为空状态，编码结果有界。
import 'dart:convert';

import '../models/phone_state.dart';

abstract final class PhoneStateCodec {
  static const version = 1;
  static final _control = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');
  static final _id = RegExp(r'^[A-Za-z0-9_.:-]{1,48}$');

  /// 任意层级损坏都只丢弃该项；整体无法解析时返回空状态。
  static PhoneState decode(String? raw) {
    if (raw == null || raw.isEmpty || raw.length > PhoneLimits.encodedBytes) {
      return PhoneState.empty;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded['v'] != version) return PhoneState.empty;
      return _state(decoded);
    } on Object {
      return PhoneState.empty;
    }
  }

  /// 编码前按上限截断；仍超出字节上限时从最旧的消息开始丢弃。
  static String encode(PhoneState state) {
    var current = normalize(state);
    var text = jsonEncode(_json(current));
    while (utf8.encode(text).length > PhoneLimits.encodedBytes) {
      final reduced = _shrink(current);
      if (reduced == null) return jsonEncode(_json(PhoneState.empty));
      current = reduced;
      text = jsonEncode(_json(current));
    }
    return text;
  }

  /// 把状态裁剪到各项上限，变更后写入前调用。
  static PhoneState normalize(PhoneState state) {
    final contacts = state.contacts.take(PhoneLimits.contacts).toList();
    final ids = contacts.map((contact) => contact.id).toSet();
    return PhoneState(
      contacts: contacts,
      threads: {
        for (final entry in state.threads.entries)
          if (ids.contains(entry.key)) entry.key: _tail(entry.value, PhoneLimits.messagesPerThread),
      },
      moments: [
        for (final moment in state.moments.take(PhoneLimits.moments))
          moment.copyWith(comments: _tail(moment.comments, PhoneLimits.commentsPerMoment)),
      ],
      notes: state.notes.take(PhoneLimits.notes).toList(),
      seenReplies: _tail(state.seenReplies, PhoneLimits.seenReplies),
    );
  }

  /// 清理文本：去除控制字符、首尾空白并截断。
  static String clean(String value, int limit) {
    final text = value.replaceAll(_control, '').trim();
    return text.length <= limit ? text : text.substring(0, limit);
  }

  static bool validId(Object? value) => value is String && _id.hasMatch(value);

  static List<T> _tail<T>(List<T> items, int limit) =>
      items.length <= limit ? items : items.sublist(items.length - limit);

  static PhoneState? _shrink(PhoneState state) {
    String? longest;
    var size = 0;
    for (final entry in state.threads.entries) {
      if (entry.value.length > size) {
        size = entry.value.length;
        longest = entry.key;
      }
    }
    if (longest != null && size > 1) {
      return state.copyWith(threads: {
        ...state.threads,
        longest: state.threads[longest]!.sublist(1),
      });
    }
    if (state.moments.isNotEmpty) {
      return state.copyWith(moments: state.moments.sublist(0, state.moments.length - 1));
    }
    if (state.notes.isNotEmpty) {
      return state.copyWith(notes: state.notes.sublist(0, state.notes.length - 1));
    }
    return null;
  }

  static PhoneState _state(Map<Object?, Object?> json) {
    final contacts = <PhoneContact>[];
    for (final item in _maps(json['contacts']).take(PhoneLimits.contacts)) {
      final contact = _contact(item);
      if (contact != null && !contacts.any((c) => c.id == contact.id)) {
        contacts.add(contact);
      }
    }
    final ids = contacts.map((contact) => contact.id).toSet();
    final threads = <String, List<PhoneMessage>>{};
    final rawThreads = json['threads'];
    if (rawThreads is Map) {
      for (final entry in rawThreads.entries) {
        final key = entry.key;
        if (key is! String || !ids.contains(key)) continue;
        final messages = [
          for (final item in _maps(entry.value)) ?_message(item),
        ];
        threads[key] = _tail(messages, PhoneLimits.messagesPerThread);
      }
    }
    return PhoneState(
      contacts: contacts,
      threads: threads,
      moments: [
        for (final item in _maps(json['moments']).take(PhoneLimits.moments)) ?_moment(item),
      ],
      notes: [
        for (final item in _maps(json['notes']).take(PhoneLimits.notes)) ?_note(item),
      ],
      seenReplies: _tail(
        [
          for (final item in json['seen'] is List ? json['seen'] as List : const [])
            if (item is String && item.length <= 96) item,
        ],
        PhoneLimits.seenReplies,
      ),
    );
  }

  static Iterable<Map<Object?, Object?>> _maps(Object? value) =>
      value is List ? value.whereType<Map<Object?, Object?>>() : const [];

  static String? _text(Object? value, int limit, {bool allowEmpty = false}) {
    if (value is! String || value.length > limit) return null;
    final text = clean(value, limit);
    return text.isEmpty && !allowEmpty ? null : text;
  }

  static int? _time(Object? value) =>
      value is int && value >= 0 && value < 8640000000000000 ? value : null;

  static String? _key(Object? value) =>
      value is String && value.isNotEmpty && value.length <= PhoneLimits.variableKeyLength && !_control.hasMatch(value)
      ? value
      : null;

  static PhoneContact? _contact(Map<Object?, Object?> json) {
    final id = json['id'];
    final name = _text(json['name'], PhoneLimits.nameLength);
    if (!validId(id) || name == null) return null;
    final unread = json['unread'];
    return PhoneContact(
      id: id as String,
      name: name,
      note: _text(json['note'], PhoneLimits.noteLength, allowEmpty: true) ?? '',
      online: json['online'] != false,
      variableKey: _key(json['var']),
      statusKey: _key(json['status']),
      unread: unread is int ? unread.clamp(0, PhoneLimits.unread) : 0,
    );
  }

  static PhoneMessage? _message(Map<Object?, Object?> json) {
    final id = json['id'];
    final text = _text(json['t'], PhoneLimits.textLength);
    final at = _time(json['at']);
    final sender = switch (json['s']) {
      'u' => PhoneSender.user,
      'c' => PhoneSender.contact,
      _ => null,
    };
    if (!validId(id) || text == null || at == null || sender == null) return null;
    return PhoneMessage(id: id as String, sender: sender, text: text, at: at, synced: json['sy'] == true);
  }

  static PhoneComment? _comment(Map<Object?, Object?> json) {
    final author = _text(json['a'], PhoneLimits.nameLength);
    final text = _text(json['t'], PhoneLimits.textLength);
    final at = _time(json['at']);
    if (author == null || text == null || at == null) return null;
    return PhoneComment(
      author: author,
      text: text,
      at: at,
      fromUser: json['u'] == true,
      synced: json['sy'] != false,
    );
  }

  static PhoneMoment? _moment(Map<Object?, Object?> json) {
    final id = json['id'];
    final author = _text(json['author'], PhoneLimits.nameLength);
    final text = _text(json['text'], PhoneLimits.textLength);
    final at = _time(json['at']);
    if (!validId(id) || author == null || text == null || at == null) return null;
    return PhoneMoment(
      id: id as String,
      author: author,
      text: text,
      at: at,
      liked: json['liked'] == true,
      fromUser: json['user'] == true,
      synced: json['sy'] != false,
      comments: _tail(
        [for (final item in _maps(json['comments'])) ?_comment(item)],
        PhoneLimits.commentsPerMoment,
      ),
    );
  }

  static PhoneNote? _note(Map<Object?, Object?> json) {
    final id = json['id'];
    final title = _text(json['title'], PhoneLimits.nameLength, allowEmpty: true);
    final text = _text(json['text'], PhoneLimits.textLength);
    final at = _time(json['at']);
    if (!validId(id) || title == null || text == null || at == null) return null;
    return PhoneNote(
      id: id as String,
      title: title,
      text: text,
      at: at,
      kind: json['kind'] == 'photo' ? PhoneNoteKind.photo : PhoneNoteKind.memo,
    );
  }

  static Map<String, Object?> _json(PhoneState state) => {
    'v': version,
    'contacts': [
      for (final c in state.contacts)
        {
          'id': c.id,
          'name': c.name,
          if (c.note.isNotEmpty) 'note': c.note,
          if (!c.online) 'online': false,
          'var': ?c.variableKey,
          'status': ?c.statusKey,
          if (c.unread > 0) 'unread': c.unread,
        },
    ],
    'threads': {
      for (final entry in state.threads.entries)
        if (entry.value.isNotEmpty)
          entry.key: [
            for (final m in entry.value)
              {
                'id': m.id,
                's': m.sender == PhoneSender.user ? 'u' : 'c',
                't': m.text,
                'at': m.at,
                if (m.synced) 'sy': true,
              },
          ],
    },
    'moments': [
      for (final m in state.moments)
        {
          'id': m.id,
          'author': m.author,
          'text': m.text,
          'at': m.at,
          if (m.liked) 'liked': true,
          if (m.fromUser) 'user': true,
          if (!m.synced) 'sy': false,
          if (m.comments.isNotEmpty)
            'comments': [
              for (final c in m.comments)
                {
                  'a': c.author,
                  't': c.text,
                  'at': c.at,
                  if (c.fromUser) 'u': true,
                  if (!c.synced) 'sy': false,
                },
            ],
        },
    ],
    'notes': [
      for (final n in state.notes)
        {
          'id': n.id,
          'title': n.title,
          'text': n.text,
          'at': n.at,
          if (n.kind == PhoneNoteKind.photo) 'kind': 'photo',
        },
    ],
    if (state.seenReplies.isNotEmpty) 'seen': state.seenReplies,
  };
}
