// 定义不含正文、提示词、地址或凭据的单次本地请求统计。
enum UsageProtocol { openAi, anthropic, gemini, other }

/// 请求用途；生产者未标注时为 null，只计入“全部用途”。
enum UsagePurpose { chat, summary, plugin, translation }

final class UsageRecord {
  UsageRecord({
    required DateTime timestamp,
    required String modelId,
    required UsageProtocol protocol,
    required int estimatedInputTokens,
    required int estimatedOutputTokens,
    required int durationMilliseconds,
    required bool success,
    UsagePurpose? purpose,
  }) : this._(
         timestamp: timestamp,
         modelId: modelId,
         protocol: protocol,
         purpose: purpose,
         inputTokens: estimatedInputTokens,
         outputTokens: estimatedOutputTokens,
         durationMilliseconds: durationMilliseconds,
         success: success,
         isEstimated: true,
       );

  UsageRecord.reported({
    required DateTime timestamp,
    required String modelId,
    required UsageProtocol protocol,
    required int? inputTokens,
    required int? outputTokens,
    int? totalTokens,
    required int durationMilliseconds,
    required bool success,
    UsagePurpose? purpose,
  }) : this._(
         timestamp: timestamp,
         modelId: modelId,
         protocol: protocol,
         purpose: purpose,
         inputTokens: inputTokens,
         outputTokens: outputTokens,
         totalTokens: totalTokens,
         durationMilliseconds: durationMilliseconds,
         success: success,
         isEstimated: false,
       );

  UsageRecord._({
    required DateTime timestamp,
    required this.modelId,
    required this.protocol,
    this.purpose,
    required this.inputTokens,
    required this.outputTokens,
    this.totalTokens,
    required this.durationMilliseconds,
    required this.success,
    required this.isEstimated,
  }) : timestamp = timestamp.toUtc() {
    if (modelId.trim().isEmpty ||
        modelId.runes.any((rune) => rune < 0x20 || rune == 0x7f) ||
        modelId.length > 256 ||
        [?inputTokens, ?outputTokens, ?totalTokens, durationMilliseconds].any(
          (value) => value < 0 || value > 0x7fffffff,
        )) {
      throw ArgumentError('Invalid usage counters or model identifier');
    }
  }

  final DateTime timestamp;
  final String modelId;
  final UsageProtocol protocol;
  final UsagePurpose? purpose;
  final int? inputTokens;
  final int? outputTokens;
  final int? totalTokens;
  final int durationMilliseconds;
  final bool success;
  final bool isEstimated;
}
