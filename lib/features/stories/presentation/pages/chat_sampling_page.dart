// 以核心三项 + 可折叠更多参数紧凑调节当前会话采样参数，不修改共享预设。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';

import '../../domain/models/chat_sampling_overrides.dart';
import '../view_models/chat_sampling_draft.dart';

String _modeLabel(ChatSamplingMode mode) => switch (mode) {
  ChatSamplingMode.inherit => '沿用预设',
  ChatSamplingMode.value => '自定',
  ChatSamplingMode.omit => '不发送',
};

const _primaryFields = <ChatSamplingField>[
  ChatSamplingField.temperature,
  ChatSamplingField.maxTokens,
  ChatSamplingField.topP,
];

const _secondaryFields = <ChatSamplingField>[
  ChatSamplingField.topK,
  ChatSamplingField.minP,
  ChatSamplingField.frequencyPenalty,
  ChatSamplingField.presencePenalty,
  ChatSamplingField.repetitionPenalty,
  ChatSamplingField.seed,
  ChatSamplingField.stop,
];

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
  late final _modeSegments = {
    for (final field in ChatSamplingField.values)
      field: [
        for (final mode in ChatSamplingMode.values)
          NyxSegment<ChatSamplingMode>(
            value: mode,
            label: _modeLabel(mode),
            semanticsLabel: '${_fieldLabel(field)}，${_modeLabel(mode)}',
          ),
      ],
  };
  late bool _showMore = _secondaryFields.any(
    (field) => _draft.modes[field] != ChatSamplingMode.inherit,
  );
  bool _saving = false;
  bool _failed = false;

  String _fieldLabel(ChatSamplingField field) => switch (field) {
    ChatSamplingField.temperature => '温度 (Temperature)',
    ChatSamplingField.topP => '核采样 (Top P)',
    ChatSamplingField.frequencyPenalty => '频率惩罚',
    ChatSamplingField.presencePenalty => '存在惩罚',
    ChatSamplingField.maxTokens => '最大回复长度',
    ChatSamplingField.topK => 'Top K',
    ChatSamplingField.minP => 'Min P',
    ChatSamplingField.repetitionPenalty => '重复惩罚',
    ChatSamplingField.stop => '停止序列',
    ChatSamplingField.seed => '种子 (Seed)',
  };

  /// 停止序列与种子没有连续取值范围，只用输入框编辑。
  (double min, double max, int divisions, double defaultValue)? _sliderSpec(
    ChatSamplingField field,
  ) => switch (field) {
    ChatSamplingField.temperature => (0, 2, 40, 1.0),
    ChatSamplingField.topP => (0, 1, 100, 0.9),
    ChatSamplingField.frequencyPenalty => (-2, 2, 80, 0.0),
    ChatSamplingField.presencePenalty => (-2, 2, 80, 0.0),
    ChatSamplingField.maxTokens => (64, 32768, 511, 2048),
    ChatSamplingField.topK => (0, 200, 200, 40),
    ChatSamplingField.minP => (0, 1, 100, 0.05),
    ChatSamplingField.repetitionPenalty => (0, 3, 300, 1.0),
    ChatSamplingField.stop || ChatSamplingField.seed => null,
  };

  String _formatValue(ChatSamplingField field, double value) {
    if (field.isInteger) return '${value.round()}';
    final fixed = value.toStringAsFixed(2);
    return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  double _sliderValue(ChatSamplingField field) {
    final spec = _sliderSpec(field);
    if (spec == null) return 0;
    final (min, max, _, fallback) = spec;
    final raw = double.tryParse((_draft.text[field] ?? '').trim());
    if (raw == null || !raw.isFinite) return fallback;
    return raw.clamp(min, max);
  }

  String? _fieldError(ChatSamplingField field) {
    if (_draft.modes[field] != ChatSamplingMode.value) return null;
    final raw = _draft.text[field]?.trim() ?? '';
    if (field == ChatSamplingField.stop) {
      final lines = ChatSamplingDraft.stopLines(raw);
      if (lines.isEmpty) return '每行填写一个停止序列';
      if (!SamplingParameters.validStop(lines)) {
        return '最多 ${SamplingParameters.maxStopSequences} 条，'
            '每条不超过 ${SamplingParameters.maxStopLength} 字';
      }
      return null;
    }
    if (raw.isEmpty) return '请调节或输入有效数值';
    if (field == ChatSamplingField.topK || field == ChatSamplingField.seed) {
      final value = int.tryParse(raw);
      final max = field == ChatSamplingField.topK
          ? SamplingParameters.maxTopK
          : SamplingParameters.maxSeed;
      if (value == null || value < 0 || value > max) {
        return '请输入 0–$max 的整数';
      }
      return null;
    }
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
      ChatSamplingField.topP ||
      ChatSamplingField.minP when value < 0 || value > 1 => '范围应在 0 到 1 之间',
      ChatSamplingField.repetitionPenalty when value < 0 || value > 3 =>
        '范围应在 0 到 3 之间',
      ChatSamplingField.frequencyPenalty || ChatSamplingField.presencePenalty
          when value < -2 || value > 2 =>
        '范围应在 -2 到 2 之间',
      _ => null,
    };
  }

  void _selectMode(ChatSamplingField field, ChatSamplingMode mode) {
    final spec = _sliderSpec(field);
    if (spec != null &&
        mode == ChatSamplingMode.value &&
        (_draft.text[field] ?? '').trim().isEmpty) {
      final formatted = _formatValue(field, spec.$4);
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

  Widget _buildFieldRow(ChatSamplingField field, bool editable) =>
      _SamplingFieldRow(
        label: _fieldLabel(field),
        mode: _draft.modes[field]!,
        modeSegments: _modeSegments[field]!,
        editable: editable,
        sliderValue: _sliderValue(field),
        sliderSpec: _sliderSpec(field),
        formatSliderValue: (value) => _formatValue(field, value),
        controller: _controllers[field]!,
        errorText: _fieldError(field),
        isInt: field.isInteger,
        multiline: field == ChatSamplingField.stop,
        onModeChanged: (mode) => _selectMode(field, mode),
        onSliderChanged: (v) => _slideValue(field, v),
        onTextChanged: (v) => _draft.edit(field, v),
        onKeyboardStep: (direction) {
          final spec = _sliderSpec(field);
          if (spec == null) return;
          final (min, max, divisions, _) = spec;
          final step = (max - min) / divisions;
          final next = (_sliderValue(field) + step * direction)
              .clamp(min, max)
              .toDouble();
          _slideValue(field, next);
        },
      );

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
    final editable = widget.canApply && !_saving;
    final theme = Theme.of(context);
    final nyx = context.nyx;

    return PopScope(
      canPop: !_saving,
      child: ListenableBuilder(
        listenable: _draft,
        builder: (context, _) {
          final secondaryCustomized = _secondaryFields
              .where((f) => _draft.modes[f] != ChatSamplingMode.inherit)
              .length;
          return Scaffold(
            appBar: AppBar(
              title: const Text('会话采样'),
              actions: [
                TextButton(
                  onPressed: editable ? _reset : null,
                  child: const Text('恢复沿用'),
                ),
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: FilledButton(
                    onPressed: editable && _draft.value != null ? _apply : null,
                    child: const Text('应用'),
                  ),
                ),
              ],
            ),
            body: SafeArea(
              top: false,
              child: FocusTraversalGroup(
                policy: WidgetOrderTraversalPolicy(),
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      if (_failed)
                        NyxNoticeBanner(
                          message: '未保存或设置已变化，请重试。',
                          actions: [
                            TextButton(
                              onPressed: editable && _draft.value != null
                                  ? _apply
                                  : null,
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      Card.outlined(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var i = 0; i < _primaryFields.length; i++) ...[
                                if (i > 0)
                                  Divider(
                                    height: 20,
                                    color: nyx.border.withValues(alpha: 0.45),
                                  ),
                                _buildFieldRow(_primaryFields[i], editable),
                              ],
                            ],
                          ),
                        ),
                      ),
                      Card.outlined(
                        margin: EdgeInsets.zero,
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            InkWell(
                              onTap: () =>
                                  setState(() => _showMore = !_showMore),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '更多采样参数',
                                            style: theme.textTheme.titleSmall,
                                          ),
                                          if (secondaryCustomized > 0)
                                            Text(
                                              '已覆盖 $secondaryCustomized 项',
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(color: nyx.accent),
                                            ),
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      _showMore
                                          ? Icons.expand_less_rounded
                                          : Icons.expand_more_rounded,
                                      color: nyx.muted,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (_showMore)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  2,
                                  14,
                                  12,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (
                                      var i = 0;
                                      i < _secondaryFields.length;
                                      i++
                                    ) ...[
                                      Divider(
                                        height: 20,
                                        color: nyx.border.withValues(
                                          alpha: 0.45,
                                        ),
                                      ),
                                      _buildFieldRow(
                                        _secondaryFields[i],
                                        editable,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SamplingFieldRow extends StatelessWidget {
  const _SamplingFieldRow({
    required this.label,
    required this.mode,
    required this.modeSegments,
    required this.editable,
    required this.sliderValue,
    required this.sliderSpec,
    required this.formatSliderValue,
    required this.controller,
    required this.errorText,
    required this.isInt,
    this.multiline = false,
    required this.onModeChanged,
    required this.onSliderChanged,
    required this.onTextChanged,
    required this.onKeyboardStep,
  });

  final String label;
  final ChatSamplingMode mode;
  final List<NyxSegment<ChatSamplingMode>> modeSegments;
  final bool editable;
  final double sliderValue;
  final (double min, double max, int divisions, double defaultValue)?
  sliderSpec;
  final String Function(double) formatSliderValue;
  final TextEditingController controller;
  final String? errorText;
  final bool isInt;
  final bool multiline;
  final ValueChanged<ChatSamplingMode> onModeChanged;
  final ValueChanged<double> onSliderChanged;
  final ValueChanged<String> onTextChanged;
  final ValueChanged<double> onKeyboardStep;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusLabel = switch (mode) {
      ChatSamplingMode.inherit => '沿用预设',
      ChatSamplingMode.omit => '不发送',
      ChatSamplingMode.value when multiline => '自定',
      ChatSamplingMode.value =>
        controller.text.trim().isEmpty ? '自定' : controller.text.trim(),
    };
    final spec = sliderSpec;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Text(
              statusLabel,
              style: theme.textTheme.labelMedium?.copyWith(
                color: mode == ChatSamplingMode.value
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        NyxSegmentedControl<ChatSamplingMode>(
          compact: true,
          segments: modeSegments,
          selected: mode,
          onChanged: editable ? onModeChanged : null,
        ),
        if (mode == ChatSamplingMode.value && spec == null)
          Semantics(
            label: '$label，当前值',
            child: TextField(
              controller: controller,
              enabled: editable,
              minLines: multiline ? 2 : 1,
              maxLines: multiline ? 5 : 1,
              keyboardType: multiline
                  ? TextInputType.multiline
                  : const TextInputType.numberWithOptions(),
              onChanged: onTextChanged,
              decoration: InputDecoration(
                isDense: true,
                hintText: multiline ? '每行一个序列' : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                errorText: errorText,
                errorMaxLines: 4,
              ),
            ),
          ),
        if (mode == ChatSamplingMode.value && spec != null) ...[
          Row(
            children: [
              Expanded(
                child: Slider(
                  value: sliderValue,
                  min: spec.$1,
                  max: spec.$2,
                  divisions: spec.$3,
                  label: label,
                  semanticFormatterCallback: formatSliderValue,
                  onChanged: editable ? onSliderChanged : null,
                ),
              ),
              const SizedBox(width: 6),
              Semantics(
                label: '$label，当前值',
                child: SizedBox(
                  width: 78,
                  child: TextField(
                    controller: controller,
                    enabled: editable,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.numberWithOptions(
                      decimal: !isInt,
                      signed: spec.$1 < 0,
                    ),
                    onChanged: onTextChanged,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 7,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      error: errorText == null ? null : const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: '$label 减小',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 30,
                  height: 30,
                ),
                padding: EdgeInsets.zero,
                onPressed: editable && sliderValue > spec.$1
                    ? () => onKeyboardStep(-1)
                    : null,
                onLongPress: editable ? () => onKeyboardStep(-1) : null,
                icon: const Icon(Icons.remove_rounded, size: 17),
              ),
              IconButton(
                tooltip: '$label 增大',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 30,
                  height: 30,
                ),
                padding: EdgeInsets.zero,
                onPressed: editable && sliderValue < spec.$2
                    ? () => onKeyboardStep(1)
                    : null,
                onLongPress: editable ? () => onKeyboardStep(1) : null,
                icon: const Icon(Icons.add_rounded, size: 17),
              ),
            ],
          ),
          if (errorText != null)
            Semantics(
              liveRegion: true,
              child: Text(
                errorText!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
        ],
      ],
    );
  }
}
