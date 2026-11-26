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
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 20, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('此词条暂不参与生成', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  '尚不支持：${unsupported.map(worldbookUnsupportedLabel).join('、')}。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
