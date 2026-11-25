// 预设的采样参数输入：留空的项不随请求发送。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';

/// Text controllers for the five sampling values of one preset draft.
final class PresetSamplingDraft {
  PresetSamplingDraft(SamplingParameters value)
    : temperature = TextEditingController(text: _text(value.temperature)),
      topP = TextEditingController(text: _text(value.topP)),
      frequencyPenalty = TextEditingController(
        text: _text(value.frequencyPenalty),
      ),
      presencePenalty = TextEditingController(
        text: _text(value.presencePenalty),
      ),
      maxTokens = TextEditingController(text: '${value.maxTokens ?? ''}');

  final TextEditingController temperature;
  final TextEditingController topP;
  final TextEditingController frequencyPenalty;
  final TextEditingController presencePenalty;
  final TextEditingController maxTokens;

  List<TextEditingController> get controllers => [
    temperature,
    topP,
    frequencyPenalty,
    presencePenalty,
    maxTokens,
  ];

  /// What the fields say; a field that does not parse counts as left empty.
  SamplingParameters get value => SamplingParameters(
    temperature: double.tryParse(temperature.text.trim()),
    topP: double.tryParse(topP.text.trim()),
    frequencyPenalty: double.tryParse(frequencyPenalty.text.trim()),
    presencePenalty: double.tryParse(presencePenalty.text.trim()),
    maxTokens: int.tryParse(maxTokens.text.trim()),
  );

  void dispose() {
    for (final controller in controllers) {
      controller.dispose();
    }
  }

  static String _text(double? value) {
    if (value == null) return '';
    return value == value.roundToDouble() ? '${value.round()}' : '$value';
  }
}

class PresetSamplingFields extends StatelessWidget {
  const PresetSamplingFields({super.key, required this.draft});

  final PresetSamplingDraft draft;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = (constraints.maxWidth - 12) / 2;
      Widget half(Widget child) => SizedBox(width: width, child: child);
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          half(
            _DecimalField(
              fieldKey: const Key('preset-temperature'),
              controller: draft.temperature,
              label: '温度',
              min: 0,
              max: SamplingParameters.maxTemperature,
            ),
          ),
          half(
            _DecimalField(
              fieldKey: const Key('preset-top-p'),
              controller: draft.topP,
              label: 'Top P',
              min: 0,
              max: 1,
            ),
          ),
          half(
            _DecimalField(
              fieldKey: const Key('preset-frequency-penalty'),
              controller: draft.frequencyPenalty,
              label: '频率惩罚',
              min: -SamplingParameters.maxPenalty,
              max: SamplingParameters.maxPenalty,
            ),
          ),
          half(
            _DecimalField(
              fieldKey: const Key('preset-presence-penalty'),
              controller: draft.presencePenalty,
              label: '存在惩罚',
              min: -SamplingParameters.maxPenalty,
              max: SamplingParameters.maxPenalty,
            ),
          ),
          SizedBox(
            width: constraints.maxWidth,
            child: TextFormField(
              key: const Key('preset-max-tokens'),
              controller: draft.maxTokens,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              decoration: const InputDecoration(labelText: '回复长度上限（token）'),
              validator: (value) {
                final text = (value ?? '').trim();
                if (text.isEmpty) return null;
                final tokens = int.tryParse(text);
                return tokens == null ||
                        tokens < 1 ||
                        tokens > SamplingParameters.maxTokensLimit
                    ? '填写 1 到 ${SamplingParameters.maxTokensLimit}'
                    : null;
              },
            ),
          ),
        ],
      );
    },
  );
}

class _DecimalField extends StatelessWidget {
  const _DecimalField({
    required this.fieldKey,
    required this.controller,
    required this.label,
    required this.min,
    required this.max,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String label;
  final double min;
  final double max;

  static final _allowed = RegExp(r'[0-9.\-]');

  String get _range =>
      '${min == min.roundToDouble() ? min.round() : min} 到 '
      '${max == max.roundToDouble() ? max.round() : max}';

  @override
  Widget build(BuildContext context) => TextFormField(
    key: fieldKey,
    controller: controller,
    keyboardType: TextInputType.numberWithOptions(
      decimal: true,
      signed: min < 0,
    ),
    inputFormatters: [
      FilteringTextInputFormatter.allow(_allowed),
      LengthLimitingTextInputFormatter(6),
    ],
    decoration: InputDecoration(labelText: label, helperText: _range),
    validator: (value) {
      final text = (value ?? '').trim();
      if (text.isEmpty) return null;
      final number = double.tryParse(text);
      return number == null || number < min || number > max
          ? '填写 $_range'
          : null;
    },
  );
}
