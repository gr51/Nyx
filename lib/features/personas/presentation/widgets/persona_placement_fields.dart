// 选择人设描述进入请求的位置；选择插入对话时展开深度与发送身份。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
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

  static String? _checkDepth(String? value) {
    final depth = int.tryParse(value ?? '');
    return depth == null || depth < 0 || depth > Persona.maxDepth
        ? '填写 0 到 ${Persona.maxDepth} 的整数'
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final labels = Theme.of(context).textTheme.labelLarge;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('描述的发送位置', style: labels),
        const SizedBox(height: 8),
        SegmentedButton<PersonaPlacement>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
              value: PersonaPlacement.inPrompt,
              label: Text('随角色设定'),
            ),
            ButtonSegment(value: PersonaPlacement.atDepth, label: Text('插入对话')),
            ButtonSegment(value: PersonaPlacement.none, label: Text('不发送')),
          ],
          selected: {placement},
          onSelectionChanged: (value) => onPlacementChanged(value.single),
        ),
        AnimatedSwitcher(
          duration: NyxMotion.duration(context, NyxMotion.medium),
          switchInCurve: NyxMotion.curve,
          switchOutCurve: NyxMotion.curve,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SizeTransition(
              sizeFactor: animation,
              alignment: Alignment.topCenter,
              child: child,
            ),
          ),
          child: placement != PersonaPlacement.atDepth
              ? const SizedBox(width: double.infinity)
              : Padding(
                  key: const ValueKey('persona-depth-options'),
                  padding: const EdgeInsets.only(top: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        key: const Key('persona-depth'),
                        controller: depth,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(3),
                        ],
                        decoration: const InputDecoration(
                          labelText: '深度',
                          helperText: '从最新消息向上数的条数，0 为最末',
                        ),
                        validator: _checkDepth,
                      ),
                      const SizedBox(height: 16),
                      Text('发送身份', style: labels),
                      const SizedBox(height: 8),
                      SegmentedButton<PromptRole>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: PromptRole.system,
                            label: Text('系统'),
                          ),
                          ButtonSegment(
                            value: PromptRole.user,
                            label: Text('用户'),
                          ),
                          ButtonSegment(
                            value: PromptRole.assistant,
                            label: Text('角色'),
                          ),
                        ],
                        selected: {role},
                        onSelectionChanged: (value) =>
                            onRoleChanged(value.single),
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}
