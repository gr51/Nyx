// 统一人设编辑与持久化共用的数量、长度和身份约束。
import 'persona.dart';

abstract final class PersonaLimits {
  static const personas = 64;
  static const name = 96;
  static const description = 16 * 1024;
  static const revision = 0x1fffffffffffff;

  static final _id = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,95}$');
  static final _avatar = RegExp(r'^persona-avatar-[a-f0-9]{64}\.png$');
  static final _controls = RegExp(r'[\x00-\x1f\x7f]');

  static bool validId(String value) => _id.stringMatch(value) == value;

  static bool validAvatarId(String value) =>
      _avatar.stringMatch(value) == value;

  static bool validName(String value) =>
      value.length <= name &&
      value.trim().isNotEmpty &&
      !value.contains(_controls);

  static bool valid(Persona value) =>
      validId(value.id) &&
      validName(value.name) &&
      value.description.length <= description &&
      !value.description.contains('\u0000') &&
      value.depth >= 0 &&
      value.depth <= Persona.maxDepth &&
      (value.avatarId == null || validAvatarId(value.avatarId!));
}
