// 编辑并显式应用会话角色提示覆盖，保存失败时保留独立草稿。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import '../../domain/models/chat_character_overrides.dart';
import '../view_models/chat_character_overrides_view_model.dart';

class ChatCharacterOverridesPage extends StatefulWidget {
  const ChatCharacterOverridesPage({super.key, required this.character, required this.initial,
    required this.canApply, required this.onApply});
  final CharacterCard character;
  final ChatCharacterOverrides initial;
  final bool canApply;
  final Future<bool> Function(ChatCharacterOverrides) onApply;
  @override
  State<ChatCharacterOverridesPage> createState() => _ChatCharacterOverridesPageState();
}
class _ChatCharacterOverridesPageState extends State<ChatCharacterOverridesPage> {
  late final _draft = ChatCharacterOverridesViewModel(widget.initial);
  late final _controllers = {for (final field in ChatCharacterField.values)
    field: TextEditingController(text: _draft.field(field) ?? _inherited(field))};
  bool _saving = false;
  bool _failed = false;
  String _inherited(ChatCharacterField field) => switch (field) {
    ChatCharacterField.description => widget.character.description,
    ChatCharacterField.personality => widget.character.personality,
    ChatCharacterField.scenario => widget.character.scenario,
  };
  Future<void> _apply() async {
    if (_saving || !widget.canApply || !_draft.value.isValid) return;
    setState(() { _saving = true; _failed = false; });
    var saved = false;
    try { saved = await widget.onApply(_draft.value); } catch (_) { saved = false; }
    if (!mounted) return;
    setState(() { _saving = false; _failed = !saved; });
    if (saved) Navigator.pop(context);
  }
  @override
  void dispose() {
    _draft.dispose();
    for (final controller in _controllers.values) { controller.dispose(); }
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => PopScope(canPop: !_saving,
    child: ListenableBuilder(listenable: _draft, builder: (context, _) => Scaffold(
      appBar: AppBar(title: const Text('角色提示词')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          for (final field in ChatCharacterField.values) ...[
            Card.outlined(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        switch (field) {
                          ChatCharacterField.description => '描述',
                          ChatCharacterField.personality => '性格',
                          ChatCharacterField.scenario => '场景',
                        },
                      ),
                      subtitle: Text(
                        _draft.field(field) == null ? '沿用角色卡' : '仅此会话',
                      ),
                      value: _draft.field(field) != null,
                      onChanged: widget.canApply && !_saving
                          ? (enabled) {
                              _draft.setField(
                                field,
                                enabled ? _controllers[field]!.text : null,
                              );
                            }
                          : null,
                    ),
                    if (_draft.field(field) != null) ...[
                      const SizedBox(height: 6),
                      TextField(
                        controller: _controllers[field],
                        minLines: 2,
                        maxLines: 5,
                        maxLength: 64 * 1024,
                        enabled: widget.canApply && !_saving,
                        onChanged: (text) => _draft.setField(field, text),
                        decoration: const InputDecoration(
                          hintText: '留空表示清空此字段',
                          counterText: '',
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
        if (!_draft.value.isValid)
          Semantics(
            liveRegion: true,
            child: Text(
              '内容过长或包含空字符',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_failed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                '未保存或设置已变化，请重试。',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ),
        const SizedBox(height: 16),
        FilledButton(onPressed: widget.canApply && !_saving && _draft.value.isValid ? _apply : null,
          child: const Text('应用')),
      ]))));
}
