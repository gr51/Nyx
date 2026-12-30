// 仅从经过验证的本地导入角色目录重建会话角色与群聊成员的头像，拒绝路径注入及符号链接。
import 'dart:io';

import '../../domain/models/chat_group.dart';
import '../../domain/models/chat_session_snapshot.dart';

final _importId = RegExp(r'^import-[0-9a-f]{64}$');

Future<ChatSessionSnapshot> restoreChatSessionPortrait(
  ChatSessionSnapshot snapshot,
  Directory documents,
) async {
  var restored = snapshot;
  final portrait = await _portraitPath(documents, snapshot.character.id);
  if (portrait != null) {
    restored = restored.copyWith(
      character: snapshot.character.withPortraitPath(portrait),
    );
  }
  final group = snapshot.group;
  if (group == null) return restored;
  final members = <ChatGroupMember>[];
  var changed = false;
  for (final member in group.members) {
    final path = await _portraitPath(documents, member.character.id);
    if (path == null) {
      members.add(member);
      continue;
    }
    changed = true;
    members.add(
      ChatGroupMember(
        character: member.character.withPortraitPath(path),
        muted: member.muted,
        trigger: member.trigger,
      ),
    );
  }
  if (!changed) return restored;
  return restored.copyWith(
    group: ChatGroup(
      members: members,
      turnMode: group.turnMode,
      manualSpeakerId: group.manualSpeakerId,
    ),
  );
}

Future<String?> _portraitPath(Directory documents, String id) async {
  if (_importId.stringMatch(id) != id) return null;
  try {
    var directory = documents;
    for (final name in ['characters-v1', id]) {
      directory = Directory.fromUri(directory.uri.resolve('$name/'));
      if (await FileSystemEntity.type(directory.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        return null;
      }
    }
    final portrait = File.fromUri(directory.uri.resolve('portrait.png'));
    if (await FileSystemEntity.type(portrait.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    return portrait.path;
  } on FileSystemException {
    // Missing/unavailable optional art must not hide a readable conversation.
    return null;
  }
}
