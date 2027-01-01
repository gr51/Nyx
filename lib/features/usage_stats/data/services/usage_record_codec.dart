// 严格映射旧 JSON 账本与 SQLite 用量文档，保留估算身份、服务商缺报计数及可选用途。
import 'dart:typed_data';

import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';

abstract final class UsageRecordCodec {
  static const legacyMaxBytes = 12 * 1024 * 1024;
  static const maxRecords = 5000;
  static const _commonFields = {
    'timestamp', 'modelId', 'protocol', 'durationMilliseconds', 'success',
  };
  static const _estimatedFields = {
    ..._commonFields, 'estimatedInputTokens', 'estimatedOutputTokens',
  };
  static const _reportedFields = {
    ..._commonFields, 'inputTokens', 'outputTokens', 'totalTokens',
  };

  static List<UsageRecord> decodeLegacy(Uint8List? bytes) {
    if (bytes == null) return const [];
    final raw = strictObject(
      decodeStrictJson(bytes, maxBytes: legacyMaxBytes),
      const {'version', 'records'},
    );
    final version = raw['version'];
    final records = raw['records'];
    if (version is! int || (version != 1 && version != 2) ||
        records is! List || records.length > maxRecords) {
      throw const FormatException('Invalid usage ledger');
    }
    final decoded = [
      for (final value in records)
        decode(value, allowReported: version == 2),
    ];
    if (version == 2 && !decoded.any((record) => !record.isEstimated)) {
      throw const FormatException('Missing reported usage records');
    }
    return decoded;
  }

  static UsageRecord decode(Object? value, {bool allowReported = true}) {
    final reported = allowReported && value is Map &&
        value.containsKey('inputTokens');
    // 用途是后加的可选字段：旧文档没有该键，新文档仅在已标注时写入。
    final tagged = allowReported && value is Map && value.containsKey('purpose');
    final fields = reported ? _reportedFields : _estimatedFields;
    final item = strictObject(value, tagged ? {...fields, 'purpose'} : fields);
    final purpose = tagged
        ? UsagePurpose.values.where((entry) => entry.name == item['purpose'])
        : null;
    if (purpose != null && purpose.length != 1) {
      throw const FormatException('Invalid usage purpose');
    }
    final protocol = UsageProtocol.values.where(
      (entry) => entry.name == item['protocol'],
    );
    final input = item[reported ? 'inputTokens' : 'estimatedInputTokens'];
    final output = item[reported ? 'outputTokens' : 'estimatedOutputTokens'];
    final total = item['totalTokens'];
    if (item['timestamp'] is! String || item['modelId'] is! String ||
        protocol.length != 1 ||
        ((input != null || !reported) && input is! int) ||
        ((output != null || !reported) && output is! int) ||
        (total != null && total is! int) ||
        item['durationMilliseconds'] is! int || item['success'] is! bool) {
      throw const FormatException('Invalid usage record');
    }
    final timestamp = DateTime.parse(item['timestamp'] as String);
    if (!timestamp.isUtc) {
      throw const FormatException('Usage timestamp must be UTC');
    }
    try {
      return reported
          ? UsageRecord.reported(
              timestamp: timestamp,
              modelId: item['modelId'] as String,
              protocol: protocol.single,
              inputTokens: input as int?,
              outputTokens: output as int?,
              totalTokens: total as int?,
              durationMilliseconds: item['durationMilliseconds'] as int,
              success: item['success'] as bool,
              purpose: purpose?.single,
            )
          : UsageRecord(
              timestamp: timestamp,
              modelId: item['modelId'] as String,
              protocol: protocol.single,
              estimatedInputTokens: input as int,
              estimatedOutputTokens: output as int,
              durationMilliseconds: item['durationMilliseconds'] as int,
              success: item['success'] as bool,
              purpose: purpose?.single,
            );
    } on ArgumentError {
      throw const FormatException('Invalid usage counters');
    }
  }

  static Map<String, Object?> encode(UsageRecord record) => {
    'timestamp': record.timestamp.toIso8601String(),
    'modelId': record.modelId,
    'protocol': record.protocol.name,
    if (record.isEstimated) ...{
      'estimatedInputTokens': record.inputTokens,
      'estimatedOutputTokens': record.outputTokens,
    } else ...{
      'inputTokens': record.inputTokens,
      'outputTokens': record.outputTokens,
      'totalTokens': record.totalTokens,
    },
    'durationMilliseconds': record.durationMilliseconds,
    'success': record.success,
    if (record.purpose case final purpose?) 'purpose': purpose.name,
  };
}
