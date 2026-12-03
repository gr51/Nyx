// 在词条编辑中说明阻止运行的导入规则，不改变原始字段或启用状态。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/worldbook_entry.dart';
import 'worldbook_labels.dart';

class WorldbookCompatibilityNotice extends StatelessWidget {
  const WorldbookCompatibilityNotice({super.key, required this.entry});

  final WorldbookEntry entry;

  @override
  Widget build(BuildContext context) {
    final unsupported = entry.compatibility.unsupportedStrategies;
    if (unsupported.isEmpty) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: colors.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: colors.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.info_outline,
                  size: 20,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '此词条暂不参与生成',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '尚不支持：${unsupported.map(worldbookUnsupportedLabel).join('、')}。',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
