// 管理人设编辑草稿（含头像选图）、原始字段变更与可保存条件，保存进度由页面独立控制。
import 'package:flutter/widgets.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/persona.dart';
import '../../domain/models/persona_limits.dart';
import '../../domain/repositories/persona_avatar_repository.dart';

String personaAvatarIssueMessage(PersonaAvatarIssue issue, [NyxStrings? s]) => switch (issue) {
  PersonaAvatarIssue.tooLarge =>
    s?.text('图片过大，请换一张较小的图片。', 'Image is too large. Please choose a smaller image.') ?? '图片过大，请换一张较小的图片。',
  PersonaAvatarIssue.invalidImage =>
    s?.text('无法识别这张图片，请换一张 PNG、JPG 或 WebP。', 'Unrecognized image. Please choose a PNG, JPG, or WebP file.') ?? '无法识别这张图片，请换一张 PNG、JPG 或 WebP。',
  PersonaAvatarIssue.unavailable =>
    s?.text('无法打开所选图片，请重试。', 'Unable to open selected image. Please retry.') ?? '无法打开所选图片，请重试。',
  PersonaAvatarIssue.storage =>
    s?.text('无法保存头像，请重试。', 'Unable to save avatar. Please retry.') ?? '无法保存头像，请重试。',
};

final class PersonaEditorViewModel extends ChangeNotifier {
  PersonaEditorViewModel(Persona? persona, {this.avatars})
    : initial = persona ?? Persona(id: newOpaqueId(), name: '') {
    name = TextEditingController(text: initial.name)..addListener(_changed);
    description = TextEditingController(text: initial.description)
      ..addListener(_changed);
    depth = TextEditingController(text: '${initial.depth}')
      ..addListener(_changed);
    _placement = initial.placement;
    _role = initial.role;
    _avatarId = initial.avatarId;
  }

  final Persona initial;

  /// Null hides the avatar picker.
  final PersonaAvatarRepository? avatars;
  late final TextEditingController name;
  late final TextEditingController description;
  late final TextEditingController depth;
  late PersonaPlacement _placement;
  late PromptRole _role;
  String? _avatarId;
  bool _pickingAvatar = false;
  bool _disposed = false;

  PersonaPlacement get placement => _placement;
  PromptRole get role => _role;
  String? get avatarId => _avatarId;
  bool get pickingAvatar => _pickingAvatar;
  bool get canPickAvatar => avatars != null && !_pickingAvatar;

  /// Why the latest avatar choice failed, if it did.
  PersonaAvatarIssue? avatarFailure;

  // 比较原始输入，避免空白名字或无效深度被规范化后绕过离开确认。
  bool get hasChanges =>
      name.text != initial.name ||
      description.text != initial.description ||
      depth.text != '${initial.depth}' ||
      placement != initial.placement ||
      role != initial.role ||
      avatarId != initial.avatarId;

  // 草稿有效性与保存进度独立，按钮可用性不会锁住返回与字段编辑。
  bool get canSave {
    final number = int.tryParse(depth.text);
    return hasChanges &&
        checkName(name.text) == null &&
        checkDescription(description.text) == null &&
        (placement != PersonaPlacement.atDepth ||
            (number != null && number >= 0 && number <= Persona.maxDepth));
  }

  Persona get draft {
    final number = int.tryParse(depth.text);
    return Persona(
      id: initial.id,
      name: name.text.trim(),
      description: description.text,
      placement: placement,
      depth: number != null && number >= 0 && number <= Persona.maxDepth
          ? number
          : initial.depth,
      role: role,
      avatarId: avatarId,
      title: initial.title,
      lorebook: initial.lorebook,
      connections: initial.connections,
    );
  }

  String? checkName(String? value, [NyxStrings? s]) {
    final text = value ?? '';
    if (text.trim().isEmpty) {
      return s?.text('请填写名字', 'Please enter a name') ?? '请填写名字';
    }
    return PersonaLimits.validName(text)
        ? null
        : (s?.text('名字包含无效字符或超出长度限制', 'Name contains invalid characters or exceeds the length limit') ?? '名字包含无效字符或超出长度限制');
  }

  String? checkDescription(String? value, [NyxStrings? s]) {
    final text = value ?? '';
    if (text.length > PersonaLimits.description) {
      return s?.text('描述超出长度限制', 'Description exceeds the length limit') ?? '描述超出长度限制';
    }
    return text.contains('\u0000')
        ? (s?.text('描述包含无效字符', 'Description contains invalid characters') ?? '描述包含无效字符')
        : null;
  }

  void changePlacement(PersonaPlacement value) {
    if (_placement == value) return;
    _placement = value;
    _changed();
  }

  void changeRole(PromptRole value) {
    if (_role == value) return;
    _role = value;
    _changed();
  }

  /// Lets the user choose an image; a cancelled choice keeps the current one.
  Future<void> pickAvatar() async {
    final source = avatars;
    if (source == null || _pickingAvatar || _disposed) return;
    _pickingAvatar = true;
    avatarFailure = null;
    notifyListeners();
    try {
      final id = await source.pick();
      if (_disposed) return;
      if (id != null) _avatarId = id;
    } on PersonaAvatarException catch (error) {
      if (!_disposed) avatarFailure = error.issue;
    } catch (_) {
      if (!_disposed) avatarFailure = PersonaAvatarIssue.storage;
    } finally {
      _pickingAvatar = false;
      if (!_disposed) notifyListeners();
    }
  }

  void removeAvatar() {
    if (_avatarId == null || _pickingAvatar) return;
    _avatarId = null;
    avatarFailure = null;
    _changed();
  }

  void _changed() => notifyListeners();

  @override
  void dispose() {
    _disposed = true;
    name.dispose();
    description.dispose();
    depth.dispose();
    super.dispose();
  }
}
