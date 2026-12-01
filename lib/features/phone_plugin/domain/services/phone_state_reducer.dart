// 小手机状态的纯函数变更：应用协议动作、用户发消息、点赞评论、备忘增删、已读与同步标记。
import 'package:nyx/domain/services/opaque_id.dart';

import '../models/phone_action.dart';
import '../models/phone_config.dart';
import '../models/phone_state.dart';
import 'phone_state_codec.dart';

final class PhoneStateReducer {
  PhoneStateReducer({int Function()? now, String Function()? newId})
    : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch),
      _newId = newId ?? (() => newOpaqueId().substring(0, 20));

  final int Function() _now;
  final String Function() _newId;

  /// 把卡片配置里的联系人补入状态；已存在的联系人保留其未读数与模型改过的资料。
  PhoneState seed(PhoneState state, PhoneConfig config) {
    final contacts = [...state.contacts];
    for (final seed in config.contacts) {
      final index = contacts.indexWhere((c) => c.id == seed.id);
      if (index < 0) {
        contacts.add(PhoneContact(
          id: seed.id,
          name: seed.name,
          note: seed.note,
          online: seed.online,
          variableKey: seed.variableKey,
          statusKey: seed.statusKey,
        ));
      } else {
        contacts[index] = contacts[index].copyWith(
          variableKey: seed.variableKey,
          statusKey: seed.statusKey,
        );
      }
    }
    return PhoneStateCodec.normalize(state.copyWith(contacts: contacts));
  }

  /// 应用回复中的动作。[openContactId] 为用户正在查看的会话，不累计未读。
  PhoneState apply(
    PhoneState state,
    List<PhoneAction> actions, {
    String? openContactId,
  }) {
    var next = state;
    for (final action in actions) {
      next = switch (action) {
        PhoneMessageAction() => _incoming(next, action, openContactId),
        PhoneMomentAction() => _moment(next, action),
        PhoneContactUpdateAction() => _updateContact(next, action),
        PhoneNoteAction() => addNote(next, action.title, action.text, photo: action.photo),
      };
    }
    return PhoneStateCodec.normalize(next);
  }

  PhoneState sendMessage(PhoneState state, String contactId, String text) {
    final body = PhoneStateCodec.clean(text, PhoneLimits.textLength);
    if (body.isEmpty || state.contact(contactId) == null) return state;
    return _append(state, contactId, PhoneMessage(
      id: _newId(),
      sender: PhoneSender.user,
      text: body,
      at: _now(),
    ));
  }

  PhoneState markRead(PhoneState state, String contactId) {
    final contact = state.contact(contactId);
    if (contact == null || contact.unread == 0) return state;
    return _replaceContact(state, contact.copyWith(unread: 0));
  }

  PhoneState toggleLike(PhoneState state, String momentId) => state.copyWith(
    moments: [
      for (final m in state.moments)
        m.id == momentId ? m.copyWith(liked: !m.liked, synced: false) : m,
    ],
  );

  PhoneState comment(PhoneState state, String momentId, String author, String text) {
    final body = PhoneStateCodec.clean(text, PhoneLimits.textLength);
    if (body.isEmpty) return state;
    return PhoneStateCodec.normalize(state.copyWith(
      moments: [
        for (final m in state.moments)
          m.id == momentId
              ? m.copyWith(comments: [
                  ...m.comments,
                  PhoneComment(
                    author: PhoneStateCodec.clean(author, PhoneLimits.nameLength),
                    text: body,
                    at: _now(),
                    fromUser: true,
                    synced: false,
                  ),
                ])
              : m,
      ],
    ));
  }

  PhoneState postMoment(PhoneState state, String author, String text) {
    final body = PhoneStateCodec.clean(text, PhoneLimits.textLength);
    if (body.isEmpty) return state;
    return PhoneStateCodec.normalize(state.copyWith(moments: [
      PhoneMoment(
        id: _newId(),
        author: PhoneStateCodec.clean(author, PhoneLimits.nameLength),
        text: body,
        at: _now(),
        fromUser: true,
        synced: false,
      ),
      ...state.moments,
    ]));
  }

  PhoneState addNote(PhoneState state, String title, String text, {bool photo = false}) {
    final body = PhoneStateCodec.clean(text, PhoneLimits.textLength);
    if (body.isEmpty) return state;
    return PhoneStateCodec.normalize(state.copyWith(notes: [
      PhoneNote(
        id: _newId(),
        title: PhoneStateCodec.clean(title, PhoneLimits.nameLength),
        text: body,
        at: _now(),
        kind: photo ? PhoneNoteKind.photo : PhoneNoteKind.memo,
      ),
      ...state.notes,
    ]));
  }

  PhoneState removeNote(PhoneState state, String noteId) =>
      state.copyWith(notes: state.notes.where((n) => n.id != noteId).toList());

  /// 本轮请求已带上的用户操作标为已同步，下一轮不再标注为新内容。
  PhoneState markSynced(PhoneState state) => state.copyWith(
    threads: {
      for (final entry in state.threads.entries)
        entry.key: [
          for (final m in entry.value) m.synced ? m : m.markSynced(),
        ],
    },
    moments: [
      for (final m in state.moments)
        m.copyWith(
          synced: true,
          comments: [for (final c in m.comments) c.synced ? c : c.markSynced()],
        ),
    ],
  );

  bool hasUnsynced(PhoneState state) =>
      state.threads.values.any((t) => t.any((m) => !m.synced)) ||
      state.moments.any((m) => !m.synced || m.comments.any((c) => !c.synced));

  PhoneState remember(PhoneState state, String fingerprint) => state.copyWith(
    seenReplies: [...state.seenReplies.where((f) => f != fingerprint), fingerprint],
  );

  /// 按 ID 或名字查找联系人，找不到时新建。
  (PhoneState, PhoneContact) _resolve(PhoneState state, String key) {
    for (final contact in state.contacts) {
      if (contact.id == key || contact.name == key) return (state, contact);
    }
    if (state.contacts.length >= PhoneLimits.contacts) {
      return (state, state.contacts.last);
    }
    final contact = PhoneContact(id: 'c-${_newId()}', name: key);
    return (state.copyWith(contacts: [...state.contacts, contact]), contact);
  }

  PhoneState _incoming(PhoneState state, PhoneMessageAction action, String? openId) {
    final (withContact, contact) = _resolve(state, action.contact);
    final appended = _append(withContact, contact.id, PhoneMessage(
      id: _newId(),
      sender: PhoneSender.contact,
      text: action.text,
      at: _now(),
      synced: true,
    ));
    if (contact.id == openId) return appended;
    final latest = appended.contact(contact.id)!;
    return _replaceContact(appended, latest.copyWith(unread: latest.unread + 1));
  }

  PhoneState _moment(PhoneState state, PhoneMomentAction action) {
    final comments = [
      for (final c in action.comments)
        PhoneComment(author: c.author, text: c.text, at: _now()),
    ];
    final target = action.replyTo;
    if (target != null && state.moments.any((m) => m.id == target)) {
      return state.copyWith(moments: [
        for (final m in state.moments)
          m.id == target ? m.copyWith(comments: [...m.comments, ...comments]) : m,
      ]);
    }
    final text = action.text;
    if (text == null) return state;
    return state.copyWith(moments: [
      PhoneMoment(
        id: _newId(),
        author: action.author,
        text: text,
        at: _now(),
        comments: comments,
      ),
      ...state.moments,
    ]);
  }

  PhoneState _updateContact(PhoneState state, PhoneContactUpdateAction action) {
    final (withContact, contact) = _resolve(state, action.contact);
    return _replaceContact(withContact, contact.copyWith(
      name: action.name,
      note: action.note,
      online: action.online,
    ));
  }

  PhoneState _append(PhoneState state, String contactId, PhoneMessage message) {
    final thread = [...state.thread(contactId), message];
    return state.copyWith(threads: {
      ...state.threads,
      contactId: thread.length <= PhoneLimits.messagesPerThread
          ? thread
          : thread.sublist(thread.length - PhoneLimits.messagesPerThread),
    });
  }

  PhoneState _replaceContact(PhoneState state, PhoneContact contact) =>
      state.copyWith(contacts: [
        for (final c in state.contacts) c.id == contact.id ? contact : c,
      ]);
}
