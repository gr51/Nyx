// 展示角色字段、可为空的备选开场白与深度提示角色选择。
import 'package:flutter/services.dart' show MaxLengthEnforcement;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';

import '../../domain/models/character_depth_prompt.dart';
import '../view_models/character_editor_view_model.dart';

class CharacterCardFields extends StatelessWidget {
  const CharacterCardFields({super.key, required this.draft});
  final CharacterEditorViewModel draft;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      for (final field in CharacterField.values) ...[
        if (field == CharacterField.opening) Text('对话', style: Theme.of(context).textTheme.titleMedium),
        if (field == CharacterField.notes) Text('创作者', style: Theme.of(context).textTheme.titleMedium),
        if (field == CharacterField.depth)
          PromptNumberField(
            controller: draft.fields[field]!,
            max: CharacterDepthPrompt.maxDepth,
            optional: draft.text(CharacterField.depthPrompt).trim().isEmpty,
          )
        else
          _text(draft.fields[field]!, field.label, field.lines, field.limit,
            requiredName: field == CharacterField.name),
        if (field == CharacterField.depth)
          PromptRoleSelector(role: draft.role, onChanged: draft.changeRole),
        if (field == CharacterField.opening) ...[
          for (var index = 0; index < draft.greetings.length; index++)
            Column(
              key: ObjectKey(draft.greetings[index]),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _text(draft.greetings[index], '其他开场白 ${index + 1}', 4, 65536,
                  allowEmptyGreeting: true),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(onPressed: () => draft.removeGreeting(draft.greetings[index]),
                    child: const Text('移除开场白')),
                ),
              ],
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(onPressed: draft.greetings.length < 128 ? draft.addGreeting : null,
              icon: const Icon(Icons.add), label: const Text('添加开场白')),
          ),
        ],
      ],
    ],
  );

  Widget _text(TextEditingController controller, String label, int lines, int limit, {
    bool requiredName = false,
    bool allowEmptyGreeting = false,
  }) => TextFormField(
    controller: controller, minLines: lines, maxLines: lines == 1 ? 1 : lines + 4,
    maxLength: limit, maxLengthEnforcement: MaxLengthEnforcement.none,
    keyboardType: lines == 1 ? TextInputType.text : TextInputType.multiline,
    decoration: InputDecoration(labelText: label, alignLabelWithHint: lines > 1),
    validator: (value) {
      final text = value ?? '';
      if (requiredName && text.trim().isEmpty) return '请填写$label';
      if (allowEmptyGreeting && text.isNotEmpty && text.trim().isEmpty) return '开场白不能仅包含空白';
      if (text.length > limit) return '最多 $limit 个字符';
      return null;
    },
  );
}
