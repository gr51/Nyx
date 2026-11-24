// 以不可操作的示意组件说明世界书条目字段，不生成虚构记录。
import 'package:material_ui/material_ui.dart';

/// 仅展示导入后世界书记录将包含的字段结构；没有记录时不生成数据。
class WorldbookPreview extends StatelessWidget {
  const WorldbookPreview({super.key});

  static const _strategies = ['Constant', 'Keyword', 'Vectorized'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Semantics(
      container: true,
      label: '世界书字段说明，当前没有可操作的记录',
      child: Opacity(
        opacity: 0.72,
        child: AbsorbPointer(
          child: IgnorePointer(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        '词条结构（示意）',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '导入完成后，每条记录会显示下列信息。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    _PreviewRow(
                      label: '启用',
                      child: Transform.scale(
                        scale: 0.8,
                        child: Switch(value: false, onChanged: null),
                      ),
                    ),
                    const SizedBox(height: 10),
                    _PreviewRow(
                      label: '策略',
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final strategy in _strategies)
                            _PreviewChip(label: strategy),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    _PreviewRow(
                      label: '概率',
                      child: _PreviewChip(label: '概率 0%'),
                    ),
                    const SizedBox(height: 10),
                    _PreviewRow(
                      label: '关键词',
                      child: _PreviewChip(label: '关键词'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewRow extends StatelessWidget {
  const _PreviewRow({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 54,
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(child: child),
      ],
    );
  }
}

class _PreviewChip extends StatelessWidget {
  const _PreviewChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: const BorderRadius.all(Radius.circular(10)),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: colors.onSurfaceVariant),
      ),
    );
  }
}
