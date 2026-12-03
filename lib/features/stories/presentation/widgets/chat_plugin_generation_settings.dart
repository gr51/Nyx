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
  })
  onChanged;

  @override
  State<ChatPluginGenerationSettings> createState() =>
      _ChatPluginGenerationSettingsState();
}

class _ChatPluginGenerationSettingsState
    extends State<ChatPluginGenerationSettings> {
  bool _saving = false;

  Future<void> _select(PluginGenerationMode mode) async {
    final policy = widget.policy;
    if (!widget.enabled ||
        _saving ||
        policy == null ||
        policy.generationMode == mode) {
      return;
    }
    setState(() => _saving = true);
    var saved = false;
    try {
      saved = await widget.onChanged(mode, expected: policy.generationMode);
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: '会话插件设置',
          context: ErrorDescription('保存插件生成权限失败'),
        ),
      );
      saved = false;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (!saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('插件生成权限未保存，请重试'),
          duration: const Duration(days: 1),
          behavior: SnackBarBehavior.floating,
          showCloseIcon: true,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final policy = widget.policy;
    final selected = policy?.generationMode;
    final enabled = widget.enabled && !_saving && policy != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Semantics(
            header: true,
            child: Text(
              '插件生成权限',
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        Semantics(
          container: true,
          explicitChildNodes: true,
          label: '插件生成权限',
          child: RadioGroup<PluginGenerationMode>(
            groupValue: selected,
            onChanged: (value) {
              if (enabled && value != null) _select(value);
            },
            child: Column(
              children: [
                for (final mode in PluginGenerationMode.values)
                  RadioListTile<PluginGenerationMode>(
                    key: ValueKey('plugin-generation-${mode.storageValue}'),
                    value: mode,
                    enabled: enabled,
                    minTileHeight: kMinInteractiveDimension,
                    title: Text(switch (mode) {
                      PluginGenerationMode.trusted => '允许插件调用模型（无需逐次确认）',
                      PluginGenerationMode.confirmEachCall => '每次调用前确认',
                      PluginGenerationMode.disabled => '禁止插件调用模型',
                    }),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
