// 选择人设描述进入请求的位置；选择插入对话时展开深度与发送身份。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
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
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          s.text('描述的发送位置', 'Description Placement'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 8),
        NyxSegmentedControl<PersonaPlacement>(
          segments: [
            NyxSegment(
              value: PersonaPlacement.inPrompt,
              label: s.text('随角色设定', 'With Character'),
            ),
            NyxSegment(
              value: PersonaPlacement.atDepth,
              label: s.text('插入对话', 'At Depth'),
            ),
            NyxSegment(
              value: PersonaPlacement.none,
              label: s.text('不发送', 'Do Not Send'),
            ),
          ],
          selected: placement,
          onChanged: onPlacementChanged,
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
}
