// 提供供应商快捷预设选项条、原生协议选择器与思考/推理参数控件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';

import '../../domain/models/model_protocol.dart';
import '../../domain/models/provider_presets.dart';
import '../view_models/model_provider_view_model.dart';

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
                    return NyxOptionChip(
                      key: Key('provider-preset-${preset.name}'),
                      label: preset.name,
                      selected: selected,
                      onTap: viewModel.saving
                          ? null
                          : () => viewModel.applyPreset(preset),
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
        NyxSegmentedControl<ModelProtocol>(
          key: const Key('provider-protocol-selector'),
          segments: [
            for (final protocol in ModelProtocol.values)
              NyxSegment<ModelProtocol>(
                value: protocol,
                label: protocolDisplayName(protocol),
              ),
          ],
          selected: viewModel.protocol,
          onChanged: viewModel.saving ? null : viewModel.setProtocol,
        ),
      ],
    );
  }
}

String defaultUserAgentDisplayName(DefaultUserAgent ua) => switch (ua) {
  DefaultUserAgent.browser => '浏览器',
  DefaultUserAgent.codex => 'Codex',
  DefaultUserAgent.claude => 'Claude',
  DefaultUserAgent.agy => 'Agy',
};

class ModelStreamingSelector extends StatelessWidget {
  const ModelStreamingSelector({super.key, required this.viewModel});

  final ModelProviderViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '默认传输方式',
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        NyxSegmentedControl<bool>(
          key: const Key('provider-streaming-selector'),
          segments: const [
            NyxSegment<bool>(value: true, label: '流式'),
            NyxSegment<bool>(value: false, label: '非流式'),
          ],
          selected: viewModel.streaming,
          compact: true,
          onChanged: viewModel.saving ? null : viewModel.setStreaming,
        ),
        const SizedBox(height: 4),
        Text(
          '所有已添加模型默认沿用此设置，也可在下方模型行单独切换。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class ModelDefaultUserAgentSelector extends StatelessWidget {
  const ModelDefaultUserAgentSelector({super.key, required this.viewModel});

  final ModelProviderViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ua = viewModel.defaultUserAgent;
    final companion = ua.companionHeaders.entries
        .map((entry) => '${entry.key}: ${entry.value}')
        .join(' · ');
    final preview = companion.isEmpty
        ? 'UA: ${ua.headerValue}'
        : 'UA: ${ua.headerValue}\n伴随 Header: $companion';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '默认 User-Agent',
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          key: const Key('provider-default-ua'),
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in DefaultUserAgent.values)
              NyxOptionChip(
                key: Key('provider-default-ua-${item.name}'),
                label: defaultUserAgentDisplayName(item),
                selected: ua == item,
                compact: true,
                onTap: viewModel.saving
                    ? null
                    : () => viewModel.setDefaultUserAgent(item),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          preview,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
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
        NyxSegmentedControl<ThinkingMode>(
          key: const Key('provider-thinking-mode'),
          segments: [
            for (final mode in ThinkingMode.values)
              NyxSegment<ThinkingMode>(
                value: mode,
                label: thinkingModeDisplayName(mode),
              ),
          ],
          selected: viewModel.thinkingMode,
          onChanged: viewModel.saving ? null : viewModel.setThinkingMode,
        ),
        const SizedBox(height: 16),
        Text(
          '推理强度',
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        NyxSegmentedControl<ReasoningEffort>(
          segments: [
            for (final effort in ReasoningEffort.values)
              NyxSegment<ReasoningEffort>(
                value: effort,
                label: reasoningEffortDisplayName(effort),
              ),
          ],
          selected: viewModel.reasoningEffort,
          compact: true,
          onChanged: viewModel.saving ? null : viewModel.setReasoningEffort,
        ),
      ],
    );
  }
}
