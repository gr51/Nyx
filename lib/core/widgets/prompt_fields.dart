// 提示词的发送身份选择与深度输入，供人设与预设条目的编辑界面共用。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/domain/models/prompt_role.dart';

import 'nyx_motion.dart';

/// Chooses who a prompt is sent as.
class PromptRoleSelector extends StatelessWidget {
  const PromptRoleSelector({
    super.key,
    required this.role,
    required this.onChanged,
  });

  final PromptRole role;
  final ValueChanged<PromptRole> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('发送身份', style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 8),
      SegmentedButton<PromptRole>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: PromptRole.system, label: Text('系统')),
          ButtonSegment(value: PromptRole.user, label: Text('用户')),
          ButtonSegment(value: PromptRole.assistant, label: Text('角色')),
        ],
        selected: {role},
        onSelectionChanged: (value) => onChanged(value.single),
      ),
    ],
  );
}

/// A whole number from 0 to [max], such as a depth in the conversation.
class PromptNumberField extends StatelessWidget {
  const PromptNumberField({
    super.key,
    required this.controller,
    required this.max,
    this.label = '深度',
    this.helper = '从最新消息向上数的条数，0 为最末',
  });

  final TextEditingController controller;
  final int max;
  final String label;
  final String? helper;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter('$max'.length),
    ],
    decoration: InputDecoration(labelText: label, helperText: helper),
    validator: (value) {
      final number = int.tryParse(value ?? '');
      return number == null || number < 0 || number > max
          ? '填写 0 到 $max 的整数'
          : null;
    },
  );
}

/// Reveals [child] below what precedes it, or hides it, with one transition.
class RevealedFields extends StatelessWidget {
  const RevealedFields({super.key, required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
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
    child: visible
        ? KeyedSubtree(key: const ValueKey('revealed'), child: child)
        : const SizedBox(width: double.infinity),
  );
}
