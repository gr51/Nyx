// 将有限白名单请求统计以原子版本文档保存为最近五千条滚动账本。
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_summary.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';

final class LocalUsageStatsRepository implements UsageStatsRepository {
  LocalUsageStatsRepository({AtomicDocumentFile? document})
    : _document =
          document ??
          const AtomicDocumentFile(
            fileName: documentFileName,
            maxBytes: maxBytes,
          );

  static const documentFileName = 'nyx-usage-v1.json';
  static const maxRecords = 5000;
  static const maxBytes = 12 * 1024 * 1024;

  final AtomicDocumentFile _document;

  @override
  Future<void> record(UsageRecord record) => _document.exclusive(() async {
    final bytes = await _document.read();
    final records = _trim([..._decode(bytes), record]);
    final next = _encodeDocument(records);
    await _document.replace(expected: bytes, next: next);
  });

  @override
  Future<UsageSummary> summarize({
    UsagePeriod period = UsagePeriod.all,
    DateTime? now,
  }) async => UsageSummary.aggregate(
    _decode(await _document.read()),
    period: period,
    now: now ?? DateTime.now(),
  );

  static List<UsageRecord> _decode(Uint8List? bytes) {
    if (bytes == null) return [];
    final raw = strictObject(
      decodeStrictJson(bytes, maxBytes: maxBytes),
      const {'version', 'records'},
    );
    if (raw['version'] != 1 ||
        raw['records'] is! List ||
        (raw['records'] as List).length > maxRecords) {
      throw const FormatException('Invalid usage ledger');
    }
    return (raw['records'] as List).map((value) {
      final item = strictObject(value, const {
        'timestamp',
        'modelId',
        'protocol',
        'estimatedInputTokens',
        'estimatedOutputTokens',
        'durationMilliseconds',
        'success',
      });
      final protocol = UsageProtocol.values.where(
        (entry) => entry.name == item['protocol'],
      );
      if (item['timestamp'] is! String ||
          item['modelId'] is! String ||
          protocol.length != 1 ||
          item['estimatedInputTokens'] is! int ||
          item['estimatedOutputTokens'] is! int ||
          item['durationMilliseconds'] is! int ||
          item['success'] is! bool) {
        throw const FormatException('Invalid usage record');
      }
      final timestamp = DateTime.parse(item['timestamp'] as String);
      if (!timestamp.isUtc) {
        throw const FormatException('Usage timestamp must be UTC');
      }
      return UsageRecord(
        timestamp: timestamp,
        modelId: item['modelId'] as String,
        protocol: protocol.single,
        estimatedInputTokens: item['estimatedInputTokens'] as int,
        estimatedOutputTokens: item['estimatedOutputTokens'] as int,
        durationMilliseconds: item['durationMilliseconds'] as int,
        success: item['success'] as bool,
      );
    }).toList();
  }

  static List<UsageRecord> _trim(List<UsageRecord> records) {
    final indexed = records.indexed.toList()
      ..sort((a, b) {
        final byTime = a.$2.timestamp.compareTo(b.$2.timestamp);
        return byTime == 0 ? a.$1.compareTo(b.$1) : byTime;
      });
    final start = max(0, indexed.length - maxRecords);
    return [for (final entry in indexed.skip(start)) entry.$2];
  }

  static Uint8List _encodeDocument(List<UsageRecord> records) {
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'version': 1,
          'records': records.map(_encodeRecord).toList(),
        }),
      ),
    );
    if (bytes.length > maxBytes) {
      throw const DocumentTooLargeException();
    }
    decodeStrictJson(bytes, maxBytes: maxBytes);
    return bytes;
  }

  static Map<String, Object> _encodeRecord(UsageRecord record) => {
    'timestamp': record.timestamp.toIso8601String(),
    'modelId': record.modelId,
    'protocol': record.protocol.name,
    'estimatedInputTokens': record.estimatedInputTokens,
    'estimatedOutputTokens': record.estimatedOutputTokens,
    'durationMilliseconds': record.durationMilliseconds,
    'success': record.success,
  };
}
