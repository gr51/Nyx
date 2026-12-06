// 编辑并显式应用会话角色提示覆盖，保存失败时保留独立草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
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
    final label = switch (field) {
      ChatCharacterField.description => '角色描述',
      ChatCharacterField.personality => '角色性格',
      ChatCharacterField.scenario => '场景设定',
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
              title: Text('覆盖$label'),
              subtitle: switch (value) {
                null => const Text('沿用角色卡'),
                '' => const Text('清空此字段'),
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
                  hintText: '留空表示清空此字段',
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
    final editable = widget.canApply && !_saving;
    return PopScope(
      canPop: !_saving,
      child: ListenableBuilder(
        listenable: _draft,
        builder: (context, _) {
          final hasAnyOverride = ChatCharacterField.values.any(
            (field) => _draft.field(field) != null,
          );
          return Scaffold(
            appBar: AppBar(
              title: const Text('角色提示词'),
              actions: [
                if (hasAnyOverride)
                  TextButton(
                    onPressed: editable ? _resetAll : null,
                    child: const Text('恢复默认'),
                  ),
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: FilledButton(
                    onPressed: editable && _draft.value.isValid ? _apply : null,
                    child: const Text('应用到此会话'),
                  ),
                ),
              ],
            ),
            body: SafeArea(
              top: false,
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                children: [
                  if (!_draft.value.isValid)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 10),
                      child: NyxNoticeBanner(message: '内容过长或包含空字符'),
                    ),
                  if (_failed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: NyxNoticeBanner(
                        message: '未保存或设置已变化，请重试。',
                        actions: [
                          TextButton(
                            onPressed: editable && _draft.value.isValid
                                ? _apply
                                : null,
                            child: const Text('重试'),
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
            ),
          );
        },
      ),
    );
  }
}
