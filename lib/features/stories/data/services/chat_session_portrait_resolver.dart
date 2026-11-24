// 仅从经过验证的本地导入角色目录重建头像，拒绝路径注入及符号链接。
import 'dart:io';

import '../../domain/models/chat_session_snapshot.dart';

final _importId = RegExp(r'^import-[0-9a-f]{64}$');

Future<ChatSessionSnapshot> restoreChatSessionPortrait(
  ChatSessionSnapshot snapshot,
  Directory documents,
) async {
  final id = snapshot.character.id;
  if (_importId.stringMatch(id) != id) return snapshot;
  try {
    var directory = documents;
    for (final name in ['characters-v1', id]) {
      directory = Directory.fromUri(directory.uri.resolve('$name/'));
      if (await FileSystemEntity.type(directory.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        return snapshot;
      }
    }
    final portrait = File.fromUri(directory.uri.resolve('portrait.png'));
    if (await FileSystemEntity.type(portrait.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return snapshot;
    }
    return snapshot.copyWith(
      character: snapshot.character.withPortraitPath(portrait.path),
    );
  } on FileSystemException {
    // Missing/unavailable optional art must not hide a readable conversation.
    return snapshot;
  }
}
