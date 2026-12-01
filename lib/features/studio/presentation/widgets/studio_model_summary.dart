// 提供模型、路由与供应商管理入口，行尾显示当前模型；未配置时以强调色引导配置。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

/// Navigation to model management with the current model as trailing value.
class StudioModelSummary extends StatelessWidget {
  const StudioModelSummary({
    super.key,
    required this.onOpenModelSettings,
    this.configured,
    this.modelLabel,
  });

  final VoidCallback onOpenModelSettings;

  /// 为空表示尚未读取，不显示行尾值。
  final bool? configured;
  final String? modelLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final needsSetup = configured == false;
    final value = needsSetup ? '去配置模型' : modelLabel;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        key: const Key('studio-model'),
        minTileHeight: 56,
        leading: Icon(Icons.memory_outlined, size: 22, color: nyx.muted),
        title: const Text('模型配置'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            if (value != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: needsSetup ? nyx.accent : nyx.muted,
                    fontWeight: needsSetup ? FontWeight.w600 : null,
                  ),
                ),
              ),
            Icon(
              Icons.chevron_right_rounded,
              color: needsSetup ? nyx.accent : nyx.muted,
            ),
          ],
        ),
        onTap: onOpenModelSettings,
      ),
    );
  }
}
