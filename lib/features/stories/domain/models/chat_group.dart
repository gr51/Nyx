// 定义群聊成员快照、轮转模式与下一发言者推导，群聊脱离角色库也能读取历史。
import 'package:nyx/features/library/domain/models/character_card.dart';

import 'chat_message_record.dart';

/// 生成前决定下一发言者的方式。
enum ChatGroupTurnMode {
  /// 按成员顺序轮转，跳过静音成员。
  roundRobin('roundRobin'),

  /// 用一次小请求让模型从可被选中的成员里挑人。
  modelPicks('modelPicks'),

  /// 完全由用户在输入框旁指定。
  manual('manual');

  const ChatGroupTurnMode(this.storageValue);

  final String storageValue;
}

/// 群聊中的一个角色：保存完整卡片快照，角色卡从角色库删除后仍可显示与发言。
final class ChatGroupMember {
  ChatGroupMember({
    required CharacterCard character,
    this.muted = false,
    this.trigger = true,
  }) : character = character.frozen() {
    if (character.id.trim().isEmpty || character.name.trim().isEmpty) {
      throw ArgumentError('Invalid group member');
    }
  }

  /// 与消息记录 `extra` 中保存的发言者身份对齐。
  String get id => character.id;
  String get name => character.name;
  final CharacterCard character;

  /// 静音成员不参与任何自动或手动发言。
  final bool muted;

  /// 关闭后模型选人不会挑中该成员；轮转模式只受 [muted] 影响。
  final bool trigger;

  bool get canSpeak => !muted;

  ChatGroupMember withMuted(bool value) =>
      ChatGroupMember(character: character, muted: value, trigger: trigger);

  ChatGroupMember withTrigger(bool value) =>
      ChatGroupMember(character: character, muted: muted, trigger: value);

  @override
  bool operator ==(Object other) =>
      other is ChatGroupMember &&
      other.id == id &&
      other.muted == muted &&
      other.trigger == trigger;

  @override
  int get hashCode => Object.hash(id, muted, trigger);

  @override
  String toString() => 'ChatGroupMember($id, muted: $muted, <redacted>)';
}

/// 会话绑定的群聊配置；成员顺序即轮转顺序。
final class ChatGroup {
  ChatGroup({
    required List<ChatGroupMember> members,
    this.turnMode = ChatGroupTurnMode.roundRobin,
    this.manualSpeakerId,
  }) : members = List<ChatGroupMember>.unmodifiable(members) {
    if (this.members.isEmpty || this.members.length > maxMembers) {
      throw ArgumentError('Invalid group size');
    }
    final ids = <String>{};
    for (final member in this.members) {
      if (!ids.add(member.id)) {
        throw ArgumentError('Duplicate group member');
      }
    }
  }

  static const maxMembers = 24;

  final List<ChatGroupMember> members;
  final ChatGroupTurnMode turnMode;

  /// 手动模式下当前指定的发言者；其他模式读取后即被下一轮覆盖。
  final String? manualSpeakerId;

  bool get isGroupLike => members.length > 1;

  ChatGroupMember? member(String? id) {
    if (id == null) return null;
    for (final member in members) {
      if (member.id == id) return member;
    }
    return null;
  }

  int indexOf(String id) => members.indexWhere((member) => member.id == id);

  /// 可参与发言的成员，保留轮转顺序。
  List<ChatGroupMember> get speakers => [
    for (final member in members)
      if (member.canSpeak) member,
  ];

  /// 可被模型选中的成员：未静音且允许触发。
  List<ChatGroupMember> get modelCandidates => [
    for (final member in members)
      if (member.canSpeak && member.trigger) member,
  ];

  /// 手动模式当前发言者；指定成员被静音或移除后为空。
  ChatGroupMember? get manualSpeaker {
    final selected = member(manualSpeakerId);
    return selected != null && selected.canSpeak ? selected : null;
  }

  /// 轮转模式下 [lastSpeakerId] 之后的下一位未静音成员。
  ///
  /// 上一位不在名单里时从头开始；全员静音时不选择任何成员。
  ChatGroupMember? nextSpeaker({String? lastSpeakerId}) {
    final available = speakers;
    if (available.isEmpty) return null;
    final last = member(lastSpeakerId);
    if (last == null) return available.first;
    var index = indexOf(last.id);
    for (var step = 0; step < members.length; step++) {
      index = (index + 1) % members.length;
      if (members[index].canSpeak) return members[index];
    }
    return available.first;
  }

  ChatGroup withMember(ChatGroupMember member) {
    if (this.member(member.id) != null) {
      return ChatGroup(
        members: [
          for (final item in members) item.id == member.id ? member : item,
        ],
        turnMode: turnMode,
        manualSpeakerId: manualSpeakerId,
      );
    }
    if (members.length >= maxMembers) {
      throw ArgumentError('Invalid group size');
    }
    return ChatGroup(
      members: [...members, member],
      turnMode: turnMode,
      manualSpeakerId: manualSpeakerId,
    );
  }

  /// 移除成员；不允许移除最后一位，群聊至少保留一个角色。
  ChatGroup withoutMember(String id) {
    final remaining = [
      for (final member in members)
        if (member.id != id) member,
    ];
    if (remaining.length == members.length) return this;
    if (remaining.isEmpty) {
      throw ArgumentError('Invalid group size');
    }
    return ChatGroup(
      members: remaining,
      turnMode: turnMode,
      manualSpeakerId: manualSpeakerId == id ? null : manualSpeakerId,
    );
  }

  ChatGroup moveMember(int from, int to) {
    if (from < 0 || from >= members.length) return this;
    final target = to.clamp(0, members.length - 1);
    if (from == target) return this;
    final reordered = [...members];
    reordered.insert(target, reordered.removeAt(from));
    return ChatGroup(
      members: reordered,
      turnMode: turnMode,
      manualSpeakerId: manualSpeakerId,
    );
  }

  ChatGroup withMuted(String id, bool muted) {
    final target = member(id);
    if (target == null) return this;
    return withMember(target.withMuted(muted));
  }

  ChatGroup withTrigger(String id, bool trigger) {
    final target = member(id);
    if (target == null) return this;
    return withMember(target.withTrigger(trigger));
  }

  ChatGroup withTurnMode(ChatGroupTurnMode mode) => ChatGroup(
    members: members,
    turnMode: mode,
    manualSpeakerId: manualSpeakerId,
  );

  ChatGroup withManualSpeaker(String? id) =>
      ChatGroup(members: members, turnMode: turnMode, manualSpeakerId: id);

  @override
  bool operator ==(Object other) {
    if (other is! ChatGroup ||
        other.turnMode != turnMode ||
        other.manualSpeakerId != manualSpeakerId ||
        other.members.length != members.length) {
      return false;
    }
    for (var index = 0; index < members.length; index++) {
      if (other.members[index] != members[index]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(turnMode, manualSpeakerId, Object.hashAll(members));

  @override
  String toString() =>
      'ChatGroup(${members.length}, ${turnMode.name}, <redacted>)';
}

extension ChatGroupMemberMessage on ChatGroupMember {
  /// 把发言者的名字与 id 写进助手消息：名字用于气泡与历史，id 用于轮转寻址。
  ChatMessageRecord tagAssistant(ChatMessageRecord record) => ChatMessageRecord(
    id: record.id,
    role: record.role,
    name: name,
    hidden: record.hidden,
    mes: record.mes,
    createdAt: record.createdAt,
    swipes: record.swipes,
    candidateIds: record.candidateIds,
    swipeId: record.swipeId,
    variables: record.variables,
    swipeInfo: record.swipeInfo,
    extra: ChatGroupSpeaker.tag(record.extra, id),
  );
}

/// 消息记录上标记发言者的私有键；头像与名字从成员快照读取。
abstract final class ChatGroupSpeaker {
  static const key = 'nyx_group_speaker';

  static String? of(ChatMessageRecord record) {
    final id = record.extra[key];
    return id is String && id.isNotEmpty ? id : null;
  }

  static Map<String, Object?> tag(Map<String, Object?> extra, String id) => {
    ...extra,
    key: id,
  };
}
