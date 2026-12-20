// 提供供应商快捷预设选项条、原生协议选择器与思考/推理参数控件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';

import '../../domain/models/model_protocol.dart';
import '../../domain/models/provider_presets.dart';
import '../view_models/model_provider_view_model.dart';

String protocolDisplayName(ModelProtocol protocol, [NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return switch (protocol) {
    ModelProtocol.openAiChat => tr('OpenAI 兼容', 'OpenAI Compatible'),
    ModelProtocol.anthropicMessages => 'Anthropic',
    ModelProtocol.geminiGenerateContent => 'Gemini',
  };
}

String thinkingModeDisplayName(ThinkingMode mode, [NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return switch (mode) {
    ThinkingMode.auto => tr('自动', 'Auto'),
    ThinkingMode.enabled => tr('开启', 'On'),
    ThinkingMode.disabled => tr('关闭', 'Off'),
  };
}

String reasoningEffortDisplayName(
  ReasoningEffort effort, [
  NyxStrings? s,
]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return switch (effort) {
    ReasoningEffort.auto => tr('默认', 'Default'),
    ReasoningEffort.low => tr('低', 'Low'),
    ReasoningEffort.medium => tr('中', 'Medium'),
    ReasoningEffort.high => tr('高', 'High'),
    ReasoningEffort.max => tr('极高', 'Max'),
  };
}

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
          NyxStrings.tr(context, '快捷预设', 'Quick presets'),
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
          NyxStrings.tr(context, '接口协议', 'Protocol'),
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
                label: protocolDisplayName(protocol, NyxStrings.of(context)),
              ),
          ],
          selected: viewModel.protocol,
          onChanged: viewModel.saving ? null : viewModel.setProtocol,
        ),
      ],
    );
  }
}

String defaultUserAgentDisplayName(
  DefaultUserAgent ua, [
  NyxStrings? s,
]) => switch (ua) {
  DefaultUserAgent.browser => s?.text('浏览器', 'Browser') ?? '浏览器',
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
    final s = NyxStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          s.text('默认传输方式', 'Default transport'),
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        NyxSegmentedControl<bool>(
          key: const Key('provider-streaming-selector'),
          segments: [
            NyxSegment<bool>(value: true, label: s.text('流式', 'Streaming')),
            NyxSegment<bool>(
              value: false,
              label: s.text('非流式', 'Non-streaming'),
            ),
          ],
          selected: viewModel.streaming,
          compact: true,
          onChanged: viewModel.saving ? null : viewModel.setStreaming,
        ),
        const SizedBox(height: 4),
        Text(
          s.text(
            '所有已添加模型默认沿用此设置，也可在下方模型行单独切换。',
            'Applied to all added models by default; can be overridden per model below.',
          ),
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
    final s = NyxStrings.of(context);
    final ua = viewModel.defaultUserAgent;
    final companion = ua.companionHeaders.entries
        .map((entry) => '${entry.key}: ${entry.value}')
        .join(' · ');
    final preview = companion.isEmpty
        ? 'UA: ${ua.headerValue}'
        : s.text(
            'UA: ${ua.headerValue}\n伴随 Header: $companion',
            'UA: ${ua.headerValue}\nCompanion headers: $companion',
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          s.text('默认 User-Agent', 'Default User-Agent'),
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
                label: defaultUserAgentDisplayName(item, s),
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
    final s = NyxStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          s.text('思考模式', 'Thinking mode'),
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
                label: thinkingModeDisplayName(mode, NyxStrings.of(context)),
              ),
          ],
          selected: viewModel.thinkingMode,
          onChanged: viewModel.saving ? null : viewModel.setThinkingMode,
        ),
        const SizedBox(height: 16),
        Text(
          s.text('推理强度', 'Reasoning effort'),
          style: theme.textTheme.labelMedium?.copyWith(
            color: viewModel.thinkingMode == ThinkingMode.disabled
                ? colors.onSurfaceVariant.withValues(alpha: 0.5)
                : colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        NyxSegmentedControl<ReasoningEffort>(
          segments: [
            for (final effort in ReasoningEffort.values)
              NyxSegment<ReasoningEffort>(
                value: effort,
                label: reasoningEffortDisplayName(effort, NyxStrings.of(context)),
              ),
          ],
          selected: viewModel.reasoningEffort,
          compact: true,
          onChanged:
              viewModel.saving ||
                  viewModel.thinkingMode == ThinkingMode.disabled
              ? null
              : viewModel.setReasoningEffort,
        ),
      ],
    );
  }
}
