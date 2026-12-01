// 小手机会话状态模型：联系人、按联系人分组的消息、动态流与备忘卡片，以及容量上限。

/// 状态各部分的容量上限；编解码器和状态变更共用，保证私有状态始终有界。
abstract final class PhoneLimits {
  static const contacts = 24;
  static const messagesPerThread = 40;
  static const moments = 24;
  static const commentsPerMoment = 10;
  static const notes = 30;
  static const nameLength = 32;
  static const noteLength = 80;
  static const textLength = 500;
  static const idLength = 48;
  static const variableKeyLength = 128;
  static const unread = 999;
  static const seenReplies = 32;

  /// 编码后的状态字节上限；私有状态文件再做一次 JSON 转义，总量仍低于 64 KiB。
  static const encodedBytes = 32 * 1024;
}

enum PhoneSender { user, contact }

enum PhoneNoteKind { memo, photo }

final class PhoneContact {
  const PhoneContact({
    required this.id,
    required this.name,
    this.note = '',
    this.online = true,
    this.variableKey,
    this.statusKey,
    this.unread = 0,
  });

  final String id;
  final String name;
  final String note;
  final bool online;
  final String? variableKey;
  final String? statusKey;
  final int unread;

  PhoneContact copyWith({
    String? name,
    String? note,
    bool? online,
    String? variableKey,
    String? statusKey,
    int? unread,
  }) => PhoneContact(
    id: id,
    name: name ?? this.name,
    note: note ?? this.note,
    online: online ?? this.online,
    variableKey: variableKey ?? this.variableKey,
    statusKey: statusKey ?? this.statusKey,
    unread: (unread ?? this.unread).clamp(0, PhoneLimits.unread),
  );
}

final class PhoneMessage {
  const PhoneMessage({
    required this.id,
    required this.sender,
    required this.text,
    required this.at,
    this.synced = false,
  });

  final String id;
  final PhoneSender sender;
  final String text;

  /// 毫秒时间戳。
  final int at;

  /// 用户发出的消息是否已随提示词交给主剧情；联系人消息写入时即为 true。
  final bool synced;

  PhoneMessage markSynced() =>
      PhoneMessage(id: id, sender: sender, text: text, at: at, synced: true);
}

final class PhoneComment {
  const PhoneComment({
    required this.author,
    required this.text,
    required this.at,
    this.fromUser = false,
    this.synced = true,
  });

  final String author;
  final String text;
  final int at;
  final bool fromUser;
  final bool synced;

  PhoneComment markSynced() => PhoneComment(
    author: author,
    text: text,
    at: at,
    fromUser: fromUser,
    synced: true,
  );
}

final class PhoneMoment {
  const PhoneMoment({
    required this.id,
    required this.author,
    required this.text,
    required this.at,
    this.liked = false,
    this.comments = const [],
    this.fromUser = false,
    this.synced = true,
  });

  final String id;
  final String author;
  final String text;
  final int at;
  final bool liked;
  final List<PhoneComment> comments;
  final bool fromUser;
  final bool synced;

  PhoneMoment copyWith({
    bool? liked,
    List<PhoneComment>? comments,
    bool? synced,
  }) => PhoneMoment(
    id: id,
    author: author,
    text: text,
    at: at,
    liked: liked ?? this.liked,
    comments: List.unmodifiable(comments ?? this.comments),
    fromUser: fromUser,
    synced: synced ?? this.synced,
  );
}

final class PhoneNote {
  const PhoneNote({
    required this.id,
    required this.title,
    required this.text,
    required this.at,
    this.kind = PhoneNoteKind.memo,
  });

  final String id;
  final String title;
  final String text;
  final int at;
  final PhoneNoteKind kind;
}

/// 单个会话的小手机状态。所有集合不可变，变更经 [copyWith] 生成新状态。
final class PhoneState {
  PhoneState({
    List<PhoneContact> contacts = const [],
    Map<String, List<PhoneMessage>> threads = const {},
    List<PhoneMoment> moments = const [],
    List<PhoneNote> notes = const [],
    List<String> seenReplies = const [],
  }) : contacts = List.unmodifiable(contacts),
       threads = Map.unmodifiable({
         for (final entry in threads.entries)
           entry.key: List<PhoneMessage>.unmodifiable(entry.value),
       }),
       moments = List.unmodifiable(moments),
       notes = List.unmodifiable(notes),
       seenReplies = List.unmodifiable(seenReplies);

  static final empty = PhoneState();

  final List<PhoneContact> contacts;

  /// 键为联系人 ID，消息按时间升序。
  final Map<String, List<PhoneMessage>> threads;

  /// 按时间降序，最新动态在前。
  final List<PhoneMoment> moments;

  /// 按时间降序。
  final List<PhoneNote> notes;

  /// 已处理过的回复指纹，避免重复完成事件写入重复内容。
  final List<String> seenReplies;

  int get totalUnread =>
      contacts.fold(0, (sum, contact) => sum + contact.unread);

  PhoneContact? contact(String id) {
    for (final contact in contacts) {
      if (contact.id == id) return contact;
    }
    return null;
  }

  List<PhoneMessage> thread(String contactId) =>
      threads[contactId] ?? const [];

  PhoneState copyWith({
    List<PhoneContact>? contacts,
    Map<String, List<PhoneMessage>>? threads,
    List<PhoneMoment>? moments,
    List<PhoneNote>? notes,
    List<String>? seenReplies,
  }) => PhoneState(
    contacts: contacts ?? this.contacts,
    threads: threads ?? this.threads,
    moments: moments ?? this.moments,
    notes: notes ?? this.notes,
    seenReplies: seenReplies ?? this.seenReplies,
  );
}
