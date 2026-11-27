// 提供当前会话运行模式切换弹窗与推荐确认卡片，支持空闲校验与安全回退提示。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/chat_runtime_mode.dart';

class RuntimeModeSwitchSheet extends StatelessWidget {
  const RuntimeModeSwitchSheet({
    super.key,
    required this.currentMode,
    required this.isGenerating,
    this.recommendation,
    this.pausedStExtensions = const [],
    required this.onSelectMode,
  });

  final ChatRuntimeMode currentMode;
  final bool isGenerating;
  final RuntimeModeRecommendation? recommendation;
  final List<String> pausedStExtensions;
  final ValueChanged<ChatRuntimeMode> onSelectMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final rec = recommendation;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text('会话运行模式', style: theme.textTheme.titleLarge),
            if (isGenerating)
              Card(
                color: colors.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    '当前正在生成回复，请等待完成或停止生成后再切换运行模式。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onErrorContainer,
                    ),
                  ),
                ),
              ),
            if (rec != null && rec.recommendedMode != currentMode)
              Card(
                color: colors.secondaryContainer.withValues(alpha: 0.6),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(
                        '建议切换到：${rec.recommendedMode == ChatRuntimeMode.compatibility ? '兼容模式 (ST + JSR)' : '原生模式 (Flutter)'}',
                        style: theme.textTheme.titleSmall,
                      ),
                      for (final reason in rec.reasons)
                        Text('• $reason', style: theme.textTheme.bodySmall),
                      if (rec.requiresUserConfirmation)
                        Text(
                          '为确保安全，需您确认后才会启用兼容环境，不会自动执行导入脚本。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            _ModeOptionTile(
              title: '原生模式 (Flutter)',
              subtitle: '轻量、低功耗，支持 SQLite 表格、原生规则引擎与 Flutter 插件槽位',
              icon: Icons.bolt_rounded,
              selected: currentMode == ChatRuntimeMode.native,
              enabled: !isGenerating,
              onTap: () => onSelectMode(ChatRuntimeMode.native),
            ),
            _ModeOptionTile(
              title: '兼容模式 (ST WebView + JSR)',
              subtitle: '按需加载真实酒馆前端、JSR 与兼容扩展；切回原生时保留启用意图',
              icon: Icons.public_rounded,
              selected: currentMode == ChatRuntimeMode.compatibility,
              enabled: !isGenerating,
              onTap: () => onSelectMode(ChatRuntimeMode.compatibility),
            ),
            if (pausedStExtensions.isNotEmpty)
              Text(
                '已暂存启用意图的 ST 扩展：${pausedStExtensions.join('、')}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ModeOptionTile extends StatelessWidget {
  const _ModeOptionTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: selected
          ? colors.primaryContainer.withValues(alpha: 0.55)
          : colors.surfaceContainerLow,
      child: ListTile(
        enabled: enabled,
        leading: Icon(
          icon,
          color: selected ? colors.primary : colors.onSurfaceVariant,
        ),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: selected
            ? Icon(Icons.check_circle_rounded, color: colors.primary)
            : const Icon(Icons.chevron_right_rounded),
        onTap: enabled ? onTap : null,
      ),
    );
  }
}
