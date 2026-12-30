// 描述一次生成请求可选的采样参数；留空的项不发送，由服务端决定。

/// Sampling choices for one generation. A null value is left out of the
/// request, so the provider's own default applies.
final class SamplingParameters {
  const SamplingParameters({
    this.temperature,
    this.topP,
    this.frequencyPenalty,
    this.presencePenalty,
    this.maxTokens,
    this.omitMaxTokens = false,
    this.topK,
    this.minP,
    this.repetitionPenalty,
    this.stop,
    this.seed,
  });

  static const maxTemperature = 2.0;
  static const maxPenalty = 2.0;
  static const maxTokensLimit = 131072;
  static const maxTopK = 1000;
  static const maxRepetitionPenalty = 3.0;
  static const maxStopSequences = 16;
  static const maxStopLength = 200;
  static const maxSeed = 0x7fffffff;

  final double? temperature;
  final double? topP;
  final double? frequencyPenalty;
  final double? presencePenalty;

  /// The longest reply to ask for, in tokens.
  final int? maxTokens;

  /// Explicitly leave the limit to the provider, bypassing transport defaults.
  final bool omitMaxTokens;

  /// 0 表示关闭，与 top_p 的 0 一样不发送。
  final int? topK;
  final double? minP;

  /// 0 表示关闭，不发送；兼容接口要求大于 0。
  final double? repetitionPenalty;

  /// 遇到任一序列即停止生成；空列表等同未设置。
  final List<String>? stop;
  final int? seed;

  bool get isEmpty =>
      temperature == null &&
      topP == null &&
      frequencyPenalty == null &&
      presencePenalty == null &&
      maxTokens == null &&
      !omitMaxTokens &&
      topK == null &&
      minP == null &&
      repetitionPenalty == null &&
      stop == null &&
      seed == null;

  /// Whether every given value lies in the range providers accept.
  bool get isValid =>
      !(omitMaxTokens && maxTokens != null) &&
      _within(temperature, 0, maxTemperature) &&
      _within(topP, 0, 1) &&
      _within(frequencyPenalty, -maxPenalty, maxPenalty) &&
      _within(presencePenalty, -maxPenalty, maxPenalty) &&
      (maxTokens == null || (maxTokens! >= 1 && maxTokens! <= maxTokensLimit)) &&
      (topK == null || (topK! >= 0 && topK! <= maxTopK)) &&
      _within(minP, 0, 1) &&
      _within(repetitionPenalty, 0, maxRepetitionPenalty) &&
      (stop == null || validStop(stop!)) &&
      (seed == null || (seed! >= 0 && seed! <= maxSeed));

  static bool validStop(List<String> value) =>
      value.length <= maxStopSequences &&
      value.every((item) => item.isNotEmpty && item.length <= maxStopLength);

  static bool _within(double? value, double min, double max) =>
      value == null || (value.isFinite && value >= min && value <= max);

  static bool _sameStop(List<String>? a, List<String>? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is SamplingParameters &&
      other.temperature == temperature &&
      other.topP == topP &&
      other.frequencyPenalty == frequencyPenalty &&
      other.presencePenalty == presencePenalty &&
      other.maxTokens == maxTokens &&
      other.omitMaxTokens == omitMaxTokens &&
      other.topK == topK &&
      other.minP == minP &&
      other.repetitionPenalty == repetitionPenalty &&
      _sameStop(other.stop, stop) &&
      other.seed == seed;

  @override
  int get hashCode => Object.hash(
    temperature,
    topP,
    frequencyPenalty,
    presencePenalty,
    maxTokens,
    omitMaxTokens,
    topK,
    minP,
    repetitionPenalty,
    stop == null ? null : Object.hashAll(stop!),
    seed,
  );
}
