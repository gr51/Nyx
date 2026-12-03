// 预设的采样参数输入：留空的项不随请求发送，进阶参数在展开后编辑。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';

/// Text controllers for the sampling values of one preset draft.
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
      maxTokens = TextEditingController(text: '${value.maxTokens ?? ''}'),
      topK = TextEditingController(text: '${value.topK ?? ''}'),
      minP = TextEditingController(text: _text(value.minP)),
      repetitionPenalty = TextEditingController(
        text: _text(value.repetitionPenalty),
      ),
      stop = TextEditingController(text: value.stop?.join('\n') ?? ''),
      seed = TextEditingController(text: '${value.seed ?? ''}');

  final TextEditingController temperature;
  final TextEditingController topP;
  final TextEditingController frequencyPenalty;
  final TextEditingController presencePenalty;
  final TextEditingController maxTokens;
  final TextEditingController topK;
  final TextEditingController minP;
  final TextEditingController repetitionPenalty;

  /// 每行一个停止序列。
  final TextEditingController stop;
  final TextEditingController seed;

  List<TextEditingController> get controllers => [
    temperature,
    topP,
    frequencyPenalty,
    presencePenalty,
    maxTokens,
    topK,
    minP,
    repetitionPenalty,
    stop,
    seed,
  ];

  /// 进阶参数（Top K、Min P、重复惩罚、种子、停止序列）是否已有内容。
  bool get hasAdvanced => [
    topK,
    minP,
    repetitionPenalty,
    stop,
    seed,
  ].any((controller) => controller.text.trim().isNotEmpty);

  static List<String> stopLines(String source) => [
    for (final line in source.split('\n'))
      if (line.replaceAll('\r', '').isNotEmpty) line.replaceAll('\r', ''),
  ];

  /// What the fields say; a field that does not parse counts as left empty.
  SamplingParameters get value => SamplingParameters(
    temperature: double.tryParse(temperature.text.trim()),
    topP: double.tryParse(topP.text.trim()),
    frequencyPenalty: double.tryParse(frequencyPenalty.text.trim()),
    presencePenalty: double.tryParse(presencePenalty.text.trim()),
    maxTokens: int.tryParse(maxTokens.text.trim()),
    topK: int.tryParse(topK.text.trim()),
    minP: double.tryParse(minP.text.trim()),
    repetitionPenalty: double.tryParse(repetitionPenalty.text.trim()),
    stop: switch (stopLines(stop.text)) {
      final lines when lines.isNotEmpty => lines,
      _ => null,
    },
    seed: int.tryParse(seed.text.trim()),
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

class PresetSamplingFields extends StatefulWidget {
  const PresetSamplingFields({super.key, required this.draft});

  final PresetSamplingDraft draft;

  @override
  State<PresetSamplingFields> createState() => _PresetSamplingFieldsState();
}

class _PresetSamplingFieldsState extends State<PresetSamplingFields> {
  PresetSamplingDraft get draft => widget.draft;

  // 已有进阶值时直接展开；展开后不再收起，避免隐藏未通过校验的输入。
  late bool _advanced = draft.hasAdvanced;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5);
      final singleColumn = (constraints.maxWidth - 12) / 2 < 140 * textScale;
      final width = singleColumn
          ? constraints.maxWidth
          : (constraints.maxWidth - 12) / 2;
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
              decoration: const InputDecoration(
                labelText: '回复长度上限（token）',
                errorMaxLines: 2,
              ),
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
          if (!_advanced)
            SizedBox(
              width: constraints.maxWidth,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const Key('preset-sampling-more'),
                  onPressed: () => setState(() => _advanced = true),
                  icon: const Icon(Icons.expand_more_rounded),
                  label: const Text('更多参数'),
                ),
              ),
            ),
          if (_advanced) ...[
            half(
              _IntegerField(
                fieldKey: const Key('preset-top-k'),
                controller: draft.topK,
                label: 'Top K',
                max: SamplingParameters.maxTopK,
              ),
            ),
            half(
              _DecimalField(
                fieldKey: const Key('preset-min-p'),
                controller: draft.minP,
                label: 'Min P',
                min: 0,
                max: 1,
              ),
            ),
            half(
              _DecimalField(
                fieldKey: const Key('preset-repetition-penalty'),
                controller: draft.repetitionPenalty,
                label: '重复惩罚',
                min: 0,
                max: SamplingParameters.maxRepetitionPenalty,
              ),
            ),
            half(
              _IntegerField(
                fieldKey: const Key('preset-seed'),
                controller: draft.seed,
                label: '种子',
                max: SamplingParameters.maxSeed,
              ),
            ),
            SizedBox(
              width: constraints.maxWidth,
              child: TextFormField(
                key: const Key('preset-stop'),
                controller: draft.stop,
                keyboardType: TextInputType.multiline,
                minLines: 1,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: '停止序列',
                  helperText: '每行一个',
                  helperMaxLines: 2,
                  errorMaxLines: 2,
                ),
                validator: (value) {
                  final lines = PresetSamplingDraft.stopLines(value ?? '');
                  if (lines.isEmpty) return null;
                  return SamplingParameters.validStop(lines)
                      ? null
                      : '最多 ${SamplingParameters.maxStopSequences} 行，'
                            '每行不超过 ${SamplingParameters.maxStopLength} 字';
                },
              ),
            ),
          ],
        ],
      );
    },
  );
}

class _IntegerField extends StatelessWidget {
  const _IntegerField({
    required this.fieldKey,
    required this.controller,
    required this.label,
    required this.max,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String label;
  final int max;

  @override
  Widget build(BuildContext context) => TextFormField(
    key: fieldKey,
    controller: controller,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter('$max'.length),
    ],
    decoration: InputDecoration(
      labelText: label,
      helperText: '0 到 $max',
      helperMaxLines: 2,
      errorMaxLines: 2,
    ),
    validator: (value) {
      final text = (value ?? '').trim();
      if (text.isEmpty) return null;
      final number = int.tryParse(text);
      return number == null || number < 0 || number > max
          ? '填写 0 到 $max'
          : null;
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
    decoration: InputDecoration(
      labelText: label,
      helperText: _range,
      helperMaxLines: 2,
      errorMaxLines: 2,
    ),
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
