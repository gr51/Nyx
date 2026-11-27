// 提供酒馆兼容矩阵、第三方许可清单及原生与兼容往返基准对比展示页面。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

import '../../domain/models/compatibility_matrix.dart';

class CompatibilityMatrixPage extends StatelessWidget {
  const CompatibilityMatrixPage({
    super.key,
    this.entries = knownCompatibilityMatrix,
    this.licenses = knownLicenseInventory,
    this.latestReport,
    this.onOpenCompatRuntime,
  });

  final List<CompatibilityMatrixEntry> entries;
  final List<ThirdPartyLicenseEntry> licenses;
  final CompatibilityBenchmarkReport? latestReport;
  final VoidCallback? onOpenCompatRuntime;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return NyxPageScaffold(
      title: '兼容矩阵与许可',
      actions: [
        if (onOpenCompatRuntime != null)
          TextButton.icon(
            onPressed: onOpenCompatRuntime,
            icon: const Icon(Icons.public_rounded, size: 18),
            label: const Text('兼容运行时'),
          ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          if (latestReport != null) ...[
            _BenchmarkCard(report: latestReport!),
            const SizedBox(height: 16),
          ],
          Text('已验证兼容矩阵', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, item) in entries.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  ListTile(
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.name,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        _StatusBadge(status: item.status),
                      ],
                    ),
                    subtitle: Text(
                      '${item.category} · ${item.version} · ${item.runtimeMode.name}\n${item.notes}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    isThreeLine: true,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text('第三方组件与许可清单', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, item) in licenses.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  ListTile(
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${item.component} (${item.version})',
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        Chip(
                          label: Text(item.license),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                    subtitle: Text(
                      '${item.includedInDefaultApk ? '默认 APK 内置' : '按需下载 / 外部参考'} · ${item.notes}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final CompatibilityStatus status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (label, bg, fg) = switch (status) {
      CompatibilityStatus.passed => (
        '通过',
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
      CompatibilityStatus.partial => (
        '部分',
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
      ),
      CompatibilityStatus.failed => (
        '失败',
        colors.errorContainer,
        colors.onErrorContainer,
      ),
      CompatibilityStatus.untested => (
        '未测',
        colors.surfaceContainerHighest,
        colors.onSurfaceVariant,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg),
      ),
    );
  }
}

class _BenchmarkCard extends StatelessWidget {
  const _BenchmarkCard({required this.report});

  final CompatibilityBenchmarkReport report;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: report.passed
          ? colors.primaryContainer.withValues(alpha: 0.45)
          : colors.errorContainer.withValues(alpha: 0.45),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Text(
              report.passed ? '往返基准比对：通过' : '往返基准比对：发现差异',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(
              '消息数 ${report.messageCountMatched ? '✓' : '✗'} · '
              'Swipe ${report.swipeIndexMatched ? '✓' : '✗'} · '
              '变量 ${report.variableParityMatched ? '✓' : '✗'} · '
              '表格修订 ${report.tableRevisionMatched ? '✓' : '✗'}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            for (final issue in report.mismatches)
              Text(
                issue,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.error),
              ),
          ],
        ),
      ),
    );
  }
}
