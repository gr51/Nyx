// 展示导入来源与支持格式说明，或承载调用方提供的文件选择按钮。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

class SmartImportSource extends StatelessWidget {
  const SmartImportSource({
    super.key,
    this.description,
    this.supported,
    this.action,
  });

  final String? description;
  final String? supported;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final s = NyxStrings.of(context);

    if (action case final button?) {
      return Align(alignment: AlignmentDirectional.centerStart, child: button);
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ExcludeSemantics(
            child: Icon(
              Icons.file_open_outlined,
              size: 32,
              color: colors.primary,
            ),
          ),
          const SizedBox(height: 12),
          if (description case final text?)
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          const SizedBox(height: 6),
          Text(
            s.text(
              '文件选择器尚未接入，此处不会选择文件。',
              'The file picker is not connected. No file can be selected here.',
            ),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 8),
          if (supported case final text?)
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.5,
              ),
            ),
        ],
      ),
    );
  }
}
