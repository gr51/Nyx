// 以静态示意展示提示词栈的顺序与角色字段，不启用或执行提示词。
import 'package:material_ui/material_ui.dart';

/// 提示词栈的静态结构。编号与角色只是字段说明，不代表已有提示词。
class PromptStackPreview extends StatelessWidget {
  const PromptStackPreview({super.key});

  static const _rows = [
    ('1', 'Main System Prompt', 'SYSTEM'),
    ('2', '细腻动作与神态描写', 'SYSTEM'),
    ('3', '结尾约束', 'USER'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Semantics(
      container: true,
      label: '提示词栈结构说明，当前没有可启用或执行的提示词',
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
                        '提示词栈（示意）',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '导入后按此结构显示段落、角色与启用状态。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    for (final row in _rows) ...[
                      _PromptRow(index: row.$1, name: row.$2, role: row.$3),
                      if (row != _rows.last)
                        Divider(height: 1, color: colors.outlineVariant),
                    ],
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

class _PromptRow extends StatelessWidget {
  const _PromptRow({
    required this.index,
    required this.name,
    required this.role,
  });

  final String index;
  final String name;
  final String role;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$index. $name',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  role,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Transform.scale(
            scale: 0.8,
            child: Switch(value: false, onChanged: null),
          ),
        ],
      ),
    );
  }
}
