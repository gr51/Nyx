// 为当前会话选择插件调用模型生成的授权档位。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/plugins/domain/models/plugin_session_policy.dart';

class ChatPluginGenerationSettings extends StatefulWidget {
  const ChatPluginGenerationSettings({
    super.key,
    required this.policy,
    required this.enabled,
    required this.onChanged,
  });

  final PluginSessionPolicy? policy;
  final bool enabled;
  final Future<bool> Function(
    PluginGenerationMode mode, {
    required PluginGenerationMode expected,
  }) onChanged;

  @override
  State<ChatPluginGenerationSettings> createState() =>
      _ChatPluginGenerationSettingsState();
}

class _ChatPluginGenerationSettingsState
    extends State<ChatPluginGenerationSettings> {
  bool _saving = false;

  Future<void> _select(PluginGenerationMode mode) async {
    final policy = widget.policy;
    if (!widget.enabled || _saving || policy == null ||
        policy.generationMode == mode) {
      return;
    }
    setState(() => _saving = true);
    var saved = false;
    try {
      saved = await widget.onChanged(
        mode,
        expected: policy.generationMode,
      );
    } catch (_) {
      saved = false;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (!saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未能保存，请重试')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final policy = widget.policy;
    final selected = policy?.generationMode;
    final enabled = widget.enabled && !_saving && policy != null;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: '插件生成权限',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text('插件生成权限'),
          ),
          for (final mode in PluginGenerationMode.values)
            RadioListTile<PluginGenerationMode>(
              key: ValueKey('plugin-generation-${mode.storageValue}'),
              value: mode,
              groupValue: selected,
              onChanged: enabled ? (value) {
                if (value != null) _select(value);
              } : null,
              title: Text(switch (mode) {
                PluginGenerationMode.trusted => '允许生成（无需逐次确认）',
                PluginGenerationMode.confirmEachCall => '每次确认',
                PluginGenerationMode.disabled => '禁用生成',
              }),
            ),
        ],
      ),
    );
  }
}
