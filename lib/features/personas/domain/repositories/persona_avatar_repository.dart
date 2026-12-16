// 约定人设头像的选图导入与按引用读取，不向界面暴露文件路径。
import 'dart:typed_data';

enum PersonaAvatarIssue { tooLarge, invalidImage, unavailable, storage }

final class PersonaAvatarException implements Exception {
  const PersonaAvatarException(this.issue);

  final PersonaAvatarIssue issue;

  @override
  String toString() => 'PersonaAvatarException(${issue.name})';
}

abstract interface class PersonaAvatarRepository {
  /// Lets the user choose an image and stores it as a managed PNG.
  ///
  /// Returns the avatar reference, or null when the user cancels.
  Future<String?> pick();

  /// The PNG bytes of a stored avatar. Throws when it is missing or damaged.
  Future<Uint8List> load(String avatarId);
}
