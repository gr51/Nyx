// 编辑并显式应用会话角色提示覆盖，保存失败时保留独立草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_app_bar_action.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_page_scaffold.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';

import '../../domain/models/chat_character_overrides.dart';
import '../../domain/models/chat_message_part.dart';
import '../view_models/chat_character_overrides_view_model.dart';

class ChatCharacterOverridesPage extends StatefulWidget {
  const ChatCharacterOverridesPage({
    super.key,
    required this.character,
    required this.initial,
    required this.canApply,
    required this.onApply,
  });

  final CharacterCard character;
  final ChatCharacterOverrides initial;
  final bool canApply;
  final Future<bool> Function(ChatCharacterOverrides) onApply;

  @override
  State<ChatCharacterOverridesPage> createState() =>
      _ChatCharacterOverridesPageState();
}

class _ChatCharacterOverridesPageState
    extends State<ChatCharacterOverridesPage> {
  late final _draft = ChatCharacterOverridesViewModel(widget.initial);
  late final _controllers = {
    for (final field in ChatCharacterField.values)
      field: TextEditingController(
        text: _draft.field(field) ?? _inherited(field),
      ),
  };
  bool _saving = false;
  bool _failed = false;

  String _inherited(ChatCharacterField field) => switch (field) {
    ChatCharacterField.description => widget.character.description,
    ChatCharacterField.personality => widget.character.personality,
    ChatCharacterField.scenario => widget.character.scenario,
  };

  Future<void> _apply() async {
    if (_saving || !widget.canApply || !_draft.value.isValid) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    var saved = false;
    try {
      saved = await widget.onApply(_draft.value);
    } catch (_) {
      saved = false;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _failed = !saved;
    });
    if (saved) Navigator.pop(context);
  }

  @override
  void dispose() {
    _draft.dispose();
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Widget _buildField(ChatCharacterField field, {required bool editable}) {
    final s = NyxStrings.of(context);
    final label = switch (field) {
      ChatCharacterField.description => s.text('角色描述', 'Description'),
      ChatCharacterField.personality => s.text('角色性格', 'Personality'),
      ChatCharacterField.scenario => s.text('场景设定', 'Scenario'),
    };
    final value = _draft.field(field);
    final controller = _controllers[field]!;
    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              minTileHeight: kMinInteractiveDimension,
              visualDensity: VisualDensity.standard,
              title: Text(s.text('覆盖$label', 'Override $label')),
              subtitle: switch (value) {
                null => Text(s.text('沿用角色卡', 'Inherit from character card')),
                '' => Text(s.text('清空此字段', 'Clear this field')),
                _ => null,
              },
              value: value != null,
              onChanged: editable
                  ? (enabled) =>
                        _draft.setField(field, enabled ? controller.text : null)
                  : null,
            ),
            if (value != null) ...[
              const SizedBox(height: 6),
              NyxFieldLabel(label),
              TextField(
                controller: controller,
                minLines: 2,
                maxLines: 5,
                maxLength: ChatMessageLimits.opening,
                enabled: editable,
                onChanged: (text) => _draft.setField(field, text),
                decoration: InputDecoration(
                  isDense: false,
                  hintText: s.text('留空表示清空此字段', 'Leave empty to clear field'),
                  hintMaxLines: 3,
                  counterText: '',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _resetAll() {
    for (final field in ChatCharacterField.values) {
      _draft.setField(field, null);
      _controllers[field]!.text = _inherited(field);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final editable = widget.canApply && !_saving;
    return PopScope(
      canPop: !_saving,
      child: ListenableBuilder(
        listenable: _draft,
        builder: (context, _) {
          final hasAnyOverride = ChatCharacterField.values.any(
            (field) => _draft.field(field) != null,
          );
          return NyxPageScaffold(
            title: s.text('角色提示词', 'Character prompts'),
            actions: [
              if (hasAnyOverride)
                NyxAppBarTextAction(
                  label: s.text('恢复默认', 'Reset'),
                  onPressed: editable ? _resetAll : null,
                ),
              NyxAppBarPrimaryAction(
                label: s.text('应用到此会话', 'Apply to session'),
                onPressed: editable && _draft.value.isValid ? _apply : null,
              ),
            ],
            body: ListView(
              keyboardDismissBehavior:
                  ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                if (!_draft.value.isValid)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: NyxNoticeBanner(
                      message: s.text(
                        '内容过长或包含空字符',
                        'Content is too long or contains null characters',
                      ),
                    ),
                  ),
                if (_failed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: NyxNoticeBanner(
                      message: s.text(
                        '未保存或设置已变化，请重试。',
                        'Not saved or settings changed. Please try again.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: editable && _draft.value.isValid
                              ? _apply
                              : null,
                          child: Text(s.retry),
                        ),
                      ],
                    ),
                  ),
                for (final field in ChatCharacterField.values) ...[
                  _buildField(field, editable: editable),
                  const SizedBox(height: 10),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
