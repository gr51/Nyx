// 提供供应商快捷预设芯片条、原生协议选择器与思考/推理参数控件。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/model_protocol.dart';
import '../../domain/models/provider_presets.dart';
import '../view_models/model_provider_view_model.dart';

// 等宽分段按最长标签的实际缩放宽度决定排列，避免压缩或隐藏协议名称。
Axis _segmentDirection(
  BuildContext context,
  double width,
  Iterable<String> labels,
) {
  final style = Theme.of(context).textTheme.labelLarge;
  var longest = 0.0;
  for (final label in labels) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    if (painter.width > longest) longest = painter.width;
    painter.dispose();
  }
  return width < (longest + 32) * labels.length
      ? Axis.vertical
      : Axis.horizontal;
}

String protocolDisplayName(ModelProtocol protocol) => switch (protocol) {
  ModelProtocol.openAiChat => 'OpenAI 兼容',
  ModelProtocol.anthropicMessages => 'Anthropic',
  ModelProtocol.geminiGenerateContent => 'Gemini',
};

String thinkingModeDisplayName(ThinkingMode mode) => switch (mode) {
  ThinkingMode.auto => '自动',
  ThinkingMode.enabled => '开启',
  ThinkingMode.disabled => '关闭',
};

String reasoningEffortDisplayName(ReasoningEffort effort) => switch (effort) {
  ReasoningEffort.auto => '默认',
  ReasoningEffort.low => '低',
  ReasoningEffort.medium => '中',
  ReasoningEffort.high => '高',
  ReasoningEffort.max => '极高',
};

class ModelProviderPresetStrip extends StatelessWidget {
  const ModelProviderPresetStrip({super.key, required this.viewModel});

  final ModelProviderViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final currentUrl = viewModel.baseUrl.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '快捷预设',
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (
                var index = 0;
                index < ProviderPresets.all.length;
                index++
              ) ...[
                if (index > 0) const SizedBox(width: 8),
                Builder(
                  builder: (context) {
                    final preset = ProviderPresets.all[index];
                    final selected =
                        preset.baseUrl.isNotEmpty &&
                        currentUrl == preset.baseUrl &&
                        viewModel.protocol == preset.protocol;
                    return ChoiceChip(
                      key: Key('provider-preset-${preset.name}'),
                      label: Text(preset.name),
                      selected: selected,
                      showCheckmark: false,
                      onSelected: viewModel.saving
                          ? null
                          : (_) => viewModel.applyPreset(preset),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class ModelProtocolSelector extends StatelessWidget {
  const ModelProtocolSelector({super.key, required this.viewModel});

  final ModelProviderViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '接口协议',
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) => SegmentedButton<ModelProtocol>(
            key: const Key('provider-protocol-selector'),
            direction: _segmentDirection(
              context,
              constraints.maxWidth,
              ModelProtocol.values.map(protocolDisplayName),
            ),
            showSelectedIcon: false,
            segments: [
              for (final protocol in ModelProtocol.values)
                ButtonSegment<ModelProtocol>(
                  value: protocol,
                  label: Text(
                    protocolDisplayName(protocol),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            selected: {viewModel.protocol},
            onSelectionChanged: viewModel.saving
                ? null
                : (selection) => viewModel.setProtocol(selection.first),
          ),
        ),
      ],
    );
  }
}

class ModelThinkingControls extends StatelessWidget {
  const ModelThinkingControls({super.key, required this.viewModel});

  final ModelProviderViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '思考模式',
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) => SegmentedButton<ThinkingMode>(
            key: const Key('provider-thinking-mode'),
            direction: _segmentDirection(
              context,
              constraints.maxWidth,
              ThinkingMode.values.map(thinkingModeDisplayName),
            ),
            showSelectedIcon: false,
            segments: [
              for (final mode in ThinkingMode.values)
                ButtonSegment<ThinkingMode>(
                  value: mode,
                  label: Text(thinkingModeDisplayName(mode)),
                ),
            ],
            selected: {viewModel.thinkingMode},
            onSelectionChanged: viewModel.saving
                ? null
                : (selection) => viewModel.setThinkingMode(selection.first),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '推理强度',
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final effort in ReasoningEffort.values)
              ChoiceChip(
                key: Key('provider-reasoning-${effort.name}'),
                label: Text(reasoningEffortDisplayName(effort)),
                selected: viewModel.reasoningEffort == effort,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                onSelected: viewModel.saving
                    ? null
                    : (_) => viewModel.setReasoningEffort(effort),
              ),
          ],
        ),
      ],
    );
  }
}
