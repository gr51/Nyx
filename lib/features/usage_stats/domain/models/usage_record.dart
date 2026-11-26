// 定义不含正文、提示词、地址或凭据的单次本地请求统计。
enum UsageProtocol { openAi, anthropic, gemini, other }

final class UsageRecord {
  UsageRecord({
    required DateTime timestamp,
    required this.modelId,
    required this.protocol,
    required this.estimatedInputTokens,
    required this.estimatedOutputTokens,
    required this.durationMilliseconds,
    required this.success,
  }) : timestamp = timestamp.toUtc() {
    if (modelId.trim().isEmpty ||
        modelId.runes.any((rune) => rune < 0x20 || rune == 0x7f) ||
        modelId.length > 256 ||
        estimatedInputTokens < 0 ||
        estimatedOutputTokens < 0 ||
        durationMilliseconds < 0 ||
        estimatedInputTokens > 0x7fffffff ||
        estimatedOutputTokens > 0x7fffffff ||
        durationMilliseconds > 0x7fffffff) {
      throw ArgumentError('Invalid usage counters or model identifier');
    }
  }

  final DateTime timestamp;
  final String modelId;
  final UsageProtocol protocol;
  final int estimatedInputTokens;
  final int estimatedOutputTokens;
  final int durationMilliseconds;
  final bool success;
}
