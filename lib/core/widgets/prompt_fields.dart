// 提示词的发送身份选择、整数输入、字段的展开收起与可折叠的分节，供人设与各类资源的编辑界面共用。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/domain/models/prompt_role.dart';

import 'package:nyx/core/widgets/nyx_form_chrome.dart';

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

/// A whole number from [min] to [max], such as a depth in the conversation.
class PromptNumberField extends StatelessWidget {
  const PromptNumberField({
    super.key,
    required this.controller,
    required this.max,
    this.min = 0,
    this.optional = false,
    this.label = '深度',
    this.helper = '从最新消息向上数的条数，0 为最末',
  });

  final TextEditingController controller;
  final int min;
  final int max;

  /// Lets the field be left empty.
  final bool optional;
  final String label;
  final String? helper;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      NyxFieldLabel(label),
      TextFormField(
        controller: controller,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter('$max'.length),
        ],
        decoration: InputDecoration(hintText: label, helperText: helper),
        validator: (value) {
          final text = value ?? '';
          if (optional && text.isEmpty) return null;
          final number = int.tryParse(text);
          return number == null || number < min || number > max
              ? '填写 $min 到 $max 的整数'
              : null;
        },
      ),
    ],
  );
}

/// A heading that opens and closes the fields under it, for settings most
/// drafts leave alone.
class FoldedFields extends StatelessWidget {
  const FoldedFields({
    super.key,
    required this.title,
    required this.open,
    required this.onToggle,
    required this.child,
    this.toggleKey,
  });

  final String title;
  final bool open;
  final VoidCallback onToggle;
  final Widget child;

  /// Finds the heading alone, which is what gets tapped.
  final Key? toggleKey;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        button: true,
        expanded: open,
        child: InkWell(
          key: toggleKey,
          borderRadius: BorderRadius.circular(12),
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: NyxMotion.duration(context),
                  curve: NyxMotion.curve,
                  child: const Icon(Icons.expand_more),
                ),
              ],
            ),
          ),
        ),
      ),
      RevealedFields(
        visible: open,
        child: Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 8),
          child: child,
        ),
      ),
    ],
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
