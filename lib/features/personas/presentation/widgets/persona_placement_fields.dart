// 选择人设描述进入请求的位置；选择插入对话时展开深度与发送身份。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';
import 'package:nyx/domain/models/prompt_role.dart';

import '../../domain/models/persona.dart';

class PersonaPlacementFields extends StatelessWidget {
  const PersonaPlacementFields({
    super.key,
    required this.placement,
    required this.role,
    required this.depth,
    required this.onPlacementChanged,
    required this.onRoleChanged,
  });

  final PersonaPlacement placement;
  final PromptRole role;
  final TextEditingController depth;
  final ValueChanged<PersonaPlacement> onPlacementChanged;
  final ValueChanged<PromptRole> onRoleChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('描述的发送位置', style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 8),
      SegmentedButton<PersonaPlacement>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: PersonaPlacement.inPrompt, label: Text('随角色设定')),
          ButtonSegment(value: PersonaPlacement.atDepth, label: Text('插入对话')),
          ButtonSegment(value: PersonaPlacement.none, label: Text('不发送')),
        ],
        selected: {placement},
        onSelectionChanged: (value) => onPlacementChanged(value.single),
      ),
      RevealedFields(
        visible: placement == PersonaPlacement.atDepth,
        child: Padding(
          padding: const EdgeInsets.only(top: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PromptNumberField(
                key: const Key('persona-depth'),
                controller: depth,
                max: Persona.maxDepth,
              ),
              const SizedBox(height: 16),
              PromptRoleSelector(role: role, onChanged: onRoleChanged),
            ],
          ),
        ),
      ),
    ],
  );
}
