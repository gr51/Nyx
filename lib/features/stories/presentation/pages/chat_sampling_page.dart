// 使用分段模式切换与滑块调节当前会话采样参数，不修改共享预设。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';

import '../../domain/models/chat_sampling_overrides.dart';
import '../view_models/chat_sampling_draft.dart';

class ChatSamplingPage extends StatefulWidget {
  const ChatSamplingPage({
    super.key,
    required this.initial,
    required this.canApply,
    required this.onApply,
  });

  final ChatSamplingOverrides initial;
  final bool canApply;
  final Future<bool> Function(ChatSamplingOverrides) onApply;

  @override
  State<ChatSamplingPage> createState() => _ChatSamplingPageState();
}

class _ChatSamplingPageState extends State<ChatSamplingPage> {
  late final _draft = ChatSamplingDraft(widget.initial);
  late final _controllers = {
    for (final field in ChatSamplingField.values)
      field: TextEditingController(text: _draft.text[field]),
  };
  bool _saving = false;
  bool _failed = false;

  String _fieldLabel(ChatSamplingField field) => switch (field) {
    ChatSamplingField.temperature => '温度 (Temperature)',
    ChatSamplingField.topP => '核采样 (Top P)',
    ChatSamplingField.frequencyPenalty => '频率惩罚',
    ChatSamplingField.presencePenalty => '存在惩罚',
    ChatSamplingField.maxTokens => '最大回复长度',
  };

  (double min, double max, int divisions, double defaultValue) _sliderSpec(
    ChatSamplingField field,
  ) => switch (field) {
    ChatSamplingField.temperature => (0, 2, 40, 1.0),
    ChatSamplingField.topP => (0, 1, 100, 0.9),
    ChatSamplingField.frequencyPenalty => (-2, 2, 80, 0.0),
    ChatSamplingField.presencePenalty => (-2, 2, 80, 0.0),
    ChatSamplingField.maxTokens => (64, 32768, 511, 2048),
  };

  String _formatValue(ChatSamplingField field, double value) {
    if (field == ChatSamplingField.maxTokens) return '${value.round()}';
    final fixed = value.toStringAsFixed(2);
    return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  double _sliderValue(ChatSamplingField field) {
    final (min, max, _, fallback) = _sliderSpec(field);
    final raw = double.tryParse((_draft.text[field] ?? '').trim());
    if (raw == null || !raw.isFinite) return fallback;
    return raw.clamp(min, max);
  }

  String? _fieldError(ChatSamplingField field) {
    if (_draft.modes[field] != ChatSamplingMode.value) return null;
    final raw = _draft.text[field]?.trim() ?? '';
    if (raw.isEmpty) return '请调节或输入有效数值';
    if (field == ChatSamplingField.maxTokens) {
      final value = int.tryParse(raw);
      if (value == null ||
          value < 1 ||
          value > SamplingParameters.maxTokensLimit) {
        return '请输入 1–${SamplingParameters.maxTokensLimit} 的整数';
      }
      return null;
    }
    final value = double.tryParse(raw);
    if (value == null || !value.isFinite) return '请输入有效数值';
    return switch (field) {
      ChatSamplingField.temperature when value < 0 || value > 2 =>
        '范围应在 0 到 2 之间',
      ChatSamplingField.topP when value < 0 || value > 1 => '范围应在 0 到 1 之间',
      ChatSamplingField.frequencyPenalty ||
      ChatSamplingField.presencePenalty when value < -2 || value > 2 =>
        '范围应在 -2 到 2 之间',
      _ => null,
    };
  }

  void _selectMode(ChatSamplingField field, ChatSamplingMode mode) {
    if (mode == ChatSamplingMode.value &&
        (_draft.text[field] ?? '').trim().isEmpty) {
      final (_, _, _, fallback) = _sliderSpec(field);
      final formatted = _formatValue(field, fallback);
      _controllers[field]!.text = formatted;
      _draft.edit(field, formatted);
    }
    _draft.mode(field, mode);
  }

  void _slideValue(ChatSamplingField field, double value) {
    final formatted = _formatValue(field, value);
    _controllers[field]!.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
    _draft.edit(field, formatted);
  }

  void _reset() {
    for (final field in ChatSamplingField.values) {
      _controllers[field]!.text = '';
      _draft.edit(field, '');
    }
    _draft.reset();
  }

  Future<void> _apply() async {
    final value = _draft.value;
    if (_saving || !widget.canApply || value == null) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    var saved = false;
    try {
      saved = await widget.onApply(value);
    } catch (_) {
      saved = false;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _failed = !saved;
    });
    if (saved) Navigator.pop(context);
  }

  @override
  void dispose() {
    _draft.dispose();
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final editable = widget.canApply && !_saving;

    return PopScope(
      canPop: !_saving,
      child: ListenableBuilder(
        listenable: _draft,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: const Text('会话采样')),
          body: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                  children: [
                    for (final field in ChatSamplingField.values) ...[
                      _SamplingFieldCard(
                        label: _fieldLabel(field),
                        mode: _draft.modes[field]!,
                        editable: editable,
                        sliderValue: _sliderValue(field),
                        sliderSpec: _sliderSpec(field),
                        controller: _controllers[field]!,
                        errorText: _fieldError(field),
                        isInt: field == ChatSamplingField.maxTokens,
                        onModeChanged: (mode) => _selectMode(field, mode),
                        onSliderChanged: (v) => _slideValue(field, v),
                        onTextChanged: (v) => _draft.edit(field, v),
                        mutedColor: nyx.muted,
                        accentColor: colors.primary,
                      ),
                      const SizedBox(height: 12),
                    ],
                  ],
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: nyx.surface,
                  border: Border(top: BorderSide(color: nyx.border)),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_failed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                '未保存或设置已变化，请重试。',
                                style: TextStyle(color: colors.error),
                              ),
                            ),
                          ),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: editable ? _reset : null,
                                child: const Text('恢复沿用'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: FilledButton(
                                onPressed: editable && _draft.value != null
                                    ? _apply
                                    : null,
                                child: const Text('应用'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SamplingFieldCard extends StatelessWidget {
  const _SamplingFieldCard({
    required this.label,
    required this.mode,
    required this.editable,
    required this.sliderValue,
    required this.sliderSpec,
    required this.controller,
    required this.errorText,
    required this.isInt,
    required this.onModeChanged,
    required this.onSliderChanged,
    required this.onTextChanged,
    required this.mutedColor,
    required this.accentColor,
  });

  final String label;
  final ChatSamplingMode mode;
  final bool editable;
  final double sliderValue;
  final (double min, double max, int divisions, double defaultValue) sliderSpec;
  final TextEditingController controller;
  final String? errorText;
  final bool isInt;
  final ValueChanged<ChatSamplingMode> onModeChanged;
  final ValueChanged<double> onSliderChanged;
  final ValueChanged<String> onTextChanged;
  final Color mutedColor;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final statusLabel = switch (mode) {
      ChatSamplingMode.inherit => '沿用预设',
      ChatSamplingMode.omit => '不发送',
      ChatSamplingMode.value =>
        controller.text.trim().isEmpty ? '自定' : controller.text.trim(),
    };
    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(label, style: theme.textTheme.titleSmall),
                ),
                Text(
                  statusLabel,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: mode == ChatSamplingMode.value
                        ? accentColor
                        : mutedColor,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            SegmentedButton<ChatSamplingMode>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: ChatSamplingMode.inherit,
                  label: Text('沿用预设'),
                ),
                ButtonSegment(
                  value: ChatSamplingMode.value,
                  label: Text('自定'),
                ),
                ButtonSegment(
                  value: ChatSamplingMode.omit,
                  label: Text('不发送'),
                ),
              ],
              selected: {mode},
              onSelectionChanged: editable
                  ? (selection) {
                      if (selection.isNotEmpty) onModeChanged(selection.first);
                    }
                  : null,
              style: ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            if (mode == ChatSamplingMode.value) ...[
              Row(
                children: [
                  Expanded(
                    child: Slider(
                      value: sliderValue,
                      min: sliderSpec.$1,
                      max: sliderSpec.$2,
                      divisions: sliderSpec.$3,
                      onChanged: editable ? onSliderChanged : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 84,
                    child: TextField(
                      controller: controller,
                      enabled: editable,
                      textAlign: TextAlign.center,
                      keyboardType: TextInputType.numberWithOptions(
                        decimal: !isInt,
                        signed: sliderSpec.$1 < 0,
                      ),
                      onChanged: onTextChanged,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (errorText case final error?)
                Text(
                  error,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.error,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
