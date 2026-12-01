// 开场选择面板：按维度展示单选/多选标签组，确认开局与重置重选。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/opening_selector_config.dart';
import '../../domain/services/opening_selector_controller.dart';
import 'native_card_runtime_builder.dart';
import 'nyx_interactive_primitives.dart';

final class OpeningSelectorPanel extends StatelessWidget {
  const OpeningSelectorPanel({super.key, required this.controller});

  final OpeningSelectorController controller;

  @override
  Widget build(BuildContext context) => NativeCardRuntimeBuilder<OpeningSelectorConfig>(
    runtime: controller,
    builder: (context, config) {
      final theme = Theme.of(context);
      final missing = controller.missing;
      final canConfirm = missing.isEmpty && controller.dirty;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(config.title, style: theme.textTheme.titleMedium),
          ),
          if (config.description case final description?) ...[
            const SizedBox(height: 4),
            Text(description, style: theme.textTheme.bodyMedium),
          ],
          for (final dimension in config.dimensions) ...[
            const SizedBox(height: 12),
            _DimensionSection(controller: controller, dimension: dimension),
          ],
          const SizedBox(height: 16),
          if (missing.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '还需选择：${missing.join('、')}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (controller.isConfirmed)
                NyxActionButton(
                  label: '重置重选',
                  iconName: 'refresh',
                  onPressed: () => runNativeCardAction(controller.reset),
                ),
              NyxActionButton(
                label: controller.isConfirmed ? '更新开局' : '确认开局',
                iconName: 'check',
                emphasis: true,
                onPressed: canConfirm
                    ? () => runNativeCardAction(controller.confirm)
                    : null,
              ),
            ],
          ),
        ],
      );
    },
  );
}

final class _DimensionSection extends StatelessWidget {
  const _DimensionSection({required this.controller, required this.dimension});

  final OpeningSelectorController controller;
  final OpeningDimension dimension;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = controller.draft[dimension.id] ?? const <String>{};
    final notes = [
      for (final option in dimension.options)
        if (selected.contains(option.id) && option.description != null)
          option.description!,
    ];
    final suffix = dimension.multiple
        ? '（可选 ${dimension.limit} 项）'
        : (dimension.required ? '' : '（可不选）');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('${dimension.label}$suffix', style: theme.textTheme.titleSmall),
        if (dimension.description case final description?)
          Text(
            description,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        const SizedBox(height: 4),
        NyxChoiceChips<String>(
          label: dimension.label,
          multiple: dimension.multiple,
          allowEmpty: !dimension.required,
          maxSelected: dimension.multiple ? dimension.limit : null,
          selected: selected,
          options: [
            for (final option in dimension.options)
              NyxChoiceOption(
                value: option.id,
                label: option.label,
                tooltip: option.description,
              ),
          ],
          onChanged: (ids) => controller.select(dimension.id, ids),
        ),
        for (final note in notes)
          Text(note, style: theme.textTheme.bodySmall),
      ],
    );
  }
}
