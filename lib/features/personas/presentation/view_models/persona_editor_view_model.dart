// 管理人设编辑草稿、原始字段变更与可保存条件，保存进度由页面独立控制。
import 'package:flutter/widgets.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/persona.dart';
import '../../domain/models/persona_limits.dart';

final class PersonaEditorViewModel extends ChangeNotifier {
  PersonaEditorViewModel(Persona? persona)
    : initial = persona ?? Persona(id: newOpaqueId(), name: '') {
    name = TextEditingController(text: initial.name)..addListener(_changed);
    description = TextEditingController(text: initial.description)
      ..addListener(_changed);
    depth = TextEditingController(text: '${initial.depth}')
      ..addListener(_changed);
    _placement = initial.placement;
    _role = initial.role;
  }

  final Persona initial;
  late final TextEditingController name;
  late final TextEditingController description;
  late final TextEditingController depth;
  late PersonaPlacement _placement;
  late PromptRole _role;

  PersonaPlacement get placement => _placement;
  PromptRole get role => _role;

  // 比较原始输入，避免空白名字或无效深度被规范化后绕过离开确认。
  bool get hasChanges =>
      name.text != initial.name ||
      description.text != initial.description ||
      depth.text != '${initial.depth}' ||
      placement != initial.placement ||
      role != initial.role;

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
    );
  }

  String? checkName(String? value) {
    final text = value ?? '';
    if (text.trim().isEmpty) return '请填写名字';
    return PersonaLimits.validName(text) ? null : '名字包含无效字符或超出长度限制';
  }

  String? checkDescription(String? value) {
    final text = value ?? '';
    if (text.length > PersonaLimits.description) return '描述超出长度限制';
    return text.contains('\u0000') ? '描述包含无效字符' : null;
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

  void _changed() => notifyListeners();

  @override
  void dispose() {
    name.dispose();
    description.dispose();
    depth.dispose();
    super.dispose();
  }
}
