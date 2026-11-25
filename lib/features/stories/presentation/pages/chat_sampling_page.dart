// 编辑当前会话的沿用、自定和不发送采样状态，失败保留草稿。
import 'package:material_ui/material_ui.dart';
import '../../domain/models/chat_sampling_overrides.dart';
import '../view_models/chat_sampling_draft.dart';

class ChatSamplingPage extends StatefulWidget {
  const ChatSamplingPage({super.key, required this.initial, required this.canApply, required this.onApply});
  final ChatSamplingOverrides initial;
  final bool canApply;
  final Future<bool> Function(ChatSamplingOverrides) onApply;
  @override
  State<ChatSamplingPage> createState() => _ChatSamplingPageState();
}
class _ChatSamplingPageState extends State<ChatSamplingPage> {
  late final _draft = ChatSamplingDraft(widget.initial);
  late final _controllers = {for (final field in ChatSamplingField.values)
    field: TextEditingController(text: _draft.text[field])};
  bool _saving = false;
  bool _failed = false;
  Future<void> _apply() async {
    final value = _draft.value;
    if (_saving || !widget.canApply || value == null) return;
    setState(() { _saving = true; _failed = false; });
    var saved = false;
    try { saved = await widget.onApply(value); } catch (_) { saved = false; }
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
      appBar: AppBar(title: const Text('会话采样')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        for (final field in ChatSamplingField.values) ...[
          DropdownButtonFormField<ChatSamplingMode>(initialValue: _draft.modes[field],
            key: ValueKey((field, _draft.modes[field])),
            decoration: InputDecoration(labelText: field.name),
            items: const [DropdownMenuItem(value: ChatSamplingMode.inherit, child: Text('沿用预设')),
              DropdownMenuItem(value: ChatSamplingMode.value, child: Text('自定')),
              DropdownMenuItem(value: ChatSamplingMode.omit, child: Text('不发送'))],
            onChanged: widget.canApply && !_saving ? (value) { if (value != null) _draft.mode(field, value); } : null),
          if (_draft.modes[field] == ChatSamplingMode.value)
            TextField(controller: _controllers[field], enabled: widget.canApply && !_saving,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              onChanged: (value) => _draft.edit(field, value),
              decoration: InputDecoration(labelText: switch (field) {
                ChatSamplingField.maxTokens => '1–131072 整数', ChatSamplingField.temperature => '0–2',
                ChatSamplingField.topP => '0–1', _ => '-2–2',
              })),
          const SizedBox(height: 20),
        ],
        if (_failed) const Text('未保存或设置已变化，请重试。'),
        TextButton(onPressed: widget.canApply && !_saving ? _draft.reset : null, child: const Text('恢复沿用')),
        FilledButton(onPressed: widget.canApply && !_saving && _draft.value != null ? _apply : null, child: const Text('应用')),
      ]))));
}
