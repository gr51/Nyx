// 为当前会话选择插件调用模型生成的授权档位。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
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
        const SnackBar(
          content: Text('插件生成权限未保存，请重试'),
          duration: Duration(seconds: 4),
          behavior: SnackBarBehavior.floating,
          showCloseIcon: true,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final policy = widget.policy;
    final selected = policy?.generationMode ?? PluginGenerationMode.confirmEachCall;
    final enabled = widget.enabled && !_saving && policy != null;
    final description = switch (selected) {
      PluginGenerationMode.trusted => '已启用的插件可直接调用当前模型，无需逐次弹窗确认。',
      PluginGenerationMode.confirmEachCall => '插件请求调用模型前会弹出确认提示。',
      PluginGenerationMode.disabled => '禁止本会话中的插件主动调用模型生成。',
    };

    return Container(
      decoration: BoxDecoration(
        color: nyx.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: nyx.border.withValues(alpha: 0.72),
          width: 0.75,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.auto_awesome_outlined,
                size: 17,
                color: nyx.accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    '模型调用权限',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: nyx.text,
                    ),
                  ),
                ),
              ),
              if (_saving)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 10),
          IgnorePointer(
            ignoring: !enabled,
            child: Opacity(
              opacity: enabled ? 1.0 : 0.55,
              child: NyxSegmentedControl<PluginGenerationMode>(
                compact: true,
                selected: selected,
                onChanged: _select,
                segments: const [
                  NyxSegment(
                    value: PluginGenerationMode.trusted,
                    label: '自动允许',
                  ),
                  NyxSegment(
                    value: PluginGenerationMode.confirmEachCall,
                    label: '每次确认',
                  ),
                  NyxSegment(
                    value: PluginGenerationMode.disabled,
                    label: '禁止调用',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            description,
            style: theme.textTheme.bodySmall?.copyWith(
              color: nyx.muted,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
