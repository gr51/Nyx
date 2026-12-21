// 约定人设头像的选图导入与按引用读取，不向界面暴露文件路径。
import 'dart:typed_data';

import 'package:nyx/domain/models/plugin_rpc_error.dart';

enum PersonaAvatarIssue { tooLarge, invalidImage, unavailable, storage }

final class PersonaAvatarException implements PluginRpcError {
  const PersonaAvatarException(this.issue);

  final PersonaAvatarIssue issue;

  @override
  String get pluginRpcErrorCode => switch (issue) {
    PersonaAvatarIssue.invalidImage => 'invalid_arguments',
    PersonaAvatarIssue.tooLarge => 'response_too_large',
    PersonaAvatarIssue.unavailable => 'unsupported',
    PersonaAvatarIssue.storage => 'operation_failed',
  };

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
