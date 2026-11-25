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
  });

  static const maxTemperature = 2.0;
  static const maxPenalty = 2.0;
  static const maxTokensLimit = 131072;

  final double? temperature;
  final double? topP;
  final double? frequencyPenalty;
  final double? presencePenalty;

  /// The longest reply to ask for, in tokens.
  final int? maxTokens;

  /// Explicitly leave the limit to the provider, bypassing transport defaults.
  final bool omitMaxTokens;

  bool get isEmpty =>
      temperature == null &&
      topP == null &&
      frequencyPenalty == null &&
      presencePenalty == null &&
      maxTokens == null && !omitMaxTokens;

  /// Whether every given value lies in the range providers accept.
  bool get isValid =>
      !(omitMaxTokens && maxTokens != null) &&
      _within(temperature, 0, maxTemperature) &&
      _within(topP, 0, 1) &&
      _within(frequencyPenalty, -maxPenalty, maxPenalty) &&
      _within(presencePenalty, -maxPenalty, maxPenalty) &&
      (maxTokens == null || (maxTokens! >= 1 && maxTokens! <= maxTokensLimit));

  static bool _within(double? value, double min, double max) =>
      value == null || (value.isFinite && value >= min && value <= max);

  @override
  bool operator ==(Object other) =>
      other is SamplingParameters &&
      other.temperature == temperature &&
      other.topP == topP &&
      other.frequencyPenalty == frequencyPenalty &&
      other.presencePenalty == presencePenalty &&
      other.maxTokens == maxTokens && other.omitMaxTokens == omitMaxTokens;

  @override
  int get hashCode => Object.hash(
    temperature,
    topP,
    frequencyPenalty,
    presencePenalty,
    maxTokens,
    omitMaxTokens,
  );
}
