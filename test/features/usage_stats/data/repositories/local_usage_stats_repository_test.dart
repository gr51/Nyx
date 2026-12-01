// 验证隐私白名单账本、时间窗、按日聚合、滚动窗口、旧 JSON 账本迁移和严格解析。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/features/usage_stats/data/repositories/local_usage_stats_repository.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_summary.dart';

import '../../../tables/in_memory_sqlite_document_store.dart';

void main() {
  late Directory root;
  late InMemorySqliteDocumentStore store;
  late LocalUsageStatsRepository repository;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-usage-');
    store = _store();
    repository = _repository(root, store);
  });

  tearDown(() async {
    await AtomicDocumentFile.drainWrites();
    await root.delete(recursive: true);
  });

  test('zero and maximum counters aggregate without narrowing or overflow', () async {
    final now = DateTime.utc(2026, 11, 28);
    final empty = await repository.summarize(now: now);
    expect(empty.requestCount, 0);
    expect(empty.successRate, 0);
    expect(empty.daily, isEmpty);
    // 旧账本只在首次打开空存储时迁移一次。
    _writeLedger(root, [for (var i = 0; i < LocalUsageStatsRepository.maxRecords; i++) {
      ..._rawRecord(now, 'model'),
      'estimatedInputTokens': 0x7fffffff,
      'estimatedOutputTokens': 0x7fffffff,
      'durationMilliseconds': 0x7fffffff,
    }]);
    final summary = await _repository(root, _store()).summarize(now: now);
    final expected = LocalUsageStatsRepository.maxRecords * 0x7fffffff;
    expect(summary.inputTokens, expected);
    expect(summary.outputTokens, expected);
    expect(summary.daily.single.inputTokens, expected);
    expect(summary.successRate, 1);
  });

  test('cannot append over corrupt storage or overwrite its contents', () async {
    final file = File('${root.path}/usage.json');
    const corrupt = '{"version":1,"records":[';
    await file.writeAsString(corrupt);
    await expectLater(repository.record(_usage(DateTime.utc(2026), modelId: 'model')), throwsFormatException);
    expect(await file.readAsString(), corrupt);
  });

  test('uses inclusive UTC windows and excludes future records', () async {
    final now = DateTime.utc(2026, 4, 8, 12);
    await repository.record(
      _usage(
        now,
        modelId: 'at-end',
        estimatedInputTokens: 1,
        estimatedOutputTokens: 2,
        success: true,
      ),
    );
    await repository.record(
      _usage(
        now.subtract(const Duration(hours: 24)),
        modelId: 'at-24h-start',
        estimatedInputTokens: 3,
        estimatedOutputTokens: 4,
        success: false,
      ),
    );
    await repository.record(
      _usage(
        now.subtract(const Duration(days: 7)),
        modelId: 'at-7d-start',
        estimatedInputTokens: 5,
        estimatedOutputTokens: 6,
        success: true,
      ),
    );
    await repository.record(
      _usage(
        now.subtract(const Duration(days: 30)),
        modelId: 'at-30d-start',
        estimatedInputTokens: 7,
        estimatedOutputTokens: 8,
        success: false,
      ),
    );
    await repository.record(
      _usage(
        DateTime.utc(2020),
        modelId: 'ancient',
        estimatedInputTokens: 9,
        estimatedOutputTokens: 10,
        success: true,
      ),
    );
    await repository.record(
      _usage(
        now.add(const Duration(microseconds: 1)),
        modelId: 'future',
        estimatedInputTokens: 11,
        estimatedOutputTokens: 12,
        success: true,
      ),
    );

    final day = await repository.summarize(
      period: UsagePeriod.last24Hours,
      now: now,
    );
    expect(day.requestCount, 2);
    expect(day.successCount, 1);
    expect(day.successRate, .5);
    expect(day.inputTokens, 4);
    expect(day.outputTokens, 6);

    expect(
      (await repository.summarize(
        period: UsagePeriod.last7Days,
        now: now,
      )).requestCount,
      3,
    );
    expect(
      (await repository.summarize(
        period: UsagePeriod.last30Days,
        now: now,
      )).requestCount,
      4,
    );
    final all = await repository.summarize(period: UsagePeriod.all, now: now);
    expect(all.requestCount, 5);
    expect(all.asOf, now);
  });

  test('reports zero success rate for an empty ledger', () async {
    final summary = await repository.summarize(
      period: UsagePeriod.last7Days,
      now: DateTime.utc(2026, 4, 8),
    );
    expect(summary.requestCount, 0);
    expect(summary.successCount, 0);
    expect(summary.successRate, 0);
    expect(summary.inputTokens, 0);
    expect(summary.outputTokens, 0);
    expect(summary.daily, isEmpty);
  });

  test(
    'normalizes timestamps to UTC and returns sorted exact-day buckets',
    () async {
      final localTime = DateTime(2026, 4, 8, 18, 30);
      final utcDay = DateTime.utc(
        localTime.toUtc().year,
        localTime.toUtc().month,
        localTime.toUtc().day,
      );
      final record = _usage(
        localTime,
        modelId: 'local-time',
        estimatedInputTokens: 3,
        estimatedOutputTokens: 4,
        success: false,
      );
      expect(record.timestamp.isUtc, isTrue);
      expect(record.timestamp, localTime.toUtc());

      await repository.record(record);
      await repository.record(
        _usage(
          utcDay.add(const Duration(days: 2)),
          modelId: 'later-day',
          estimatedInputTokens: 5,
          estimatedOutputTokens: 6,
          success: true,
        ),
      );
      await repository.record(
        _usage(
          utcDay.subtract(const Duration(days: 1)),
          modelId: 'earlier-day',
          estimatedInputTokens: 7,
          estimatedOutputTokens: 8,
          success: true,
        ),
      );

      final summary = await repository.summarize(
        period: UsagePeriod.all,
        now: utcDay.add(const Duration(days: 10)),
      );
      expect(summary.daily.map((bucket) => bucket.day), [
        utcDay.subtract(const Duration(days: 1)),
        utcDay,
        utcDay.add(const Duration(days: 2)),
      ]);
      expect(summary.daily[1].requestCount, 1);
      expect(summary.daily[1].successCount, 0);
      expect(summary.daily[1].inputTokens, 3);
      expect(summary.daily[1].outputTokens, 4);
    },
  );

  test('retains only the newest five thousand records in time order', () async {
    final base = DateTime.utc(2026, 1, 1);
    final records = [
      for (var index = 0; index < LocalUsageStatsRepository.maxRecords; index++)
        _rawRecord(base.add(Duration(seconds: index)), 'old-$index'),
    ];
    _writeLedger(root, records);

    await repository.record(
      _usage(base.add(const Duration(days: 10)), modelId: 'newest'),
    );
    await repository.record(
      _usage(base.subtract(const Duration(days: 10)), modelId: 'too-old'),
    );

    final stored = await _stored(store);
    expect(stored, hasLength(LocalUsageStatsRepository.maxRecords));
    expect((stored.first as Map)['modelId'], 'old-1');
    expect((stored.last as Map)['modelId'], 'newest');
    expect(
      stored.map((entry) => (entry as Map)['timestamp'] as String),
      orderedEquals(
        [for (final entry in stored) (entry as Map)['timestamp'] as String]
          ..sort(),
      ),
    );
    expect(
      stored.any((entry) => (entry as Map)['modelId'] == 'too-old'),
      isFalse,
    );
  });

  test('keeps equal timestamps in insertion order', () async {
    final timestamp = DateTime.utc(2026, 4, 8);
    for (final modelId in ['first', 'second', 'third']) {
      await repository.record(_usage(timestamp, modelId: modelId));
    }
    final stored = await _stored(store);
    expect(stored.map((entry) => (entry as Map)['modelId']), [
      'first',
      'second',
      'third',
    ]);
  });

  test('serializes concurrent writes without losing records', () async {
    final base = DateTime.utc(2026, 4, 8);
    await Future.wait([
      for (var index = 0; index < 40; index++)
        repository.record(
          _usage(base.add(Duration(seconds: index)), modelId: 'model-$index'),
        ),
    ]);

    final restarted = _repository(root, store);
    final summary = await restarted.summarize(
      period: UsagePeriod.all,
      now: base.add(const Duration(minutes: 1)),
    );
    expect(summary.requestCount, 40);
    final stored = await _stored(store);
    expect(stored.map((entry) => (entry as Map)['modelId']), [
      for (var index = 0; index < 40; index++) 'model-$index',
    ]);
  });

  test('persists failures and only private request metadata', () async {
    await repository.record(
      _usage(
        DateTime.utc(2026, 4, 8),
        modelId: 'model-private-safe',
        protocol: UsageProtocol.gemini,
        estimatedInputTokens: 17,
        estimatedOutputTokens: 23,
        durationMilliseconds: 456,
        success: false,
      ),
    );
    final restarted = await _repository(root, store)
        .summarize(period: UsagePeriod.all, now: DateTime.utc(2026, 4, 9));
    expect(restarted.requestCount, 1);
    expect(restarted.successCount, 0);
    expect(restarted.successRate, 0);
    expect(restarted.inputTokens, 17);
    expect(restarted.outputTokens, 23);

    final raw = jsonEncode(await _stored(store));
    expect(raw, isNot(contains('prompt')));
    expect(raw, isNot(contains('apiKey')));
    expect(raw, isNot(contains('content')));
    final record = (await _stored(store)).single as Map;
    expect(record.keys.toSet(), {
      'timestamp',
      'modelId',
      'protocol',
      'estimatedInputTokens',
      'estimatedOutputTokens',
      'durationMilliseconds',
      'success',
    });
    expect(record['protocol'], 'gemini');
    expect(record['durationMilliseconds'], 456);
    expect(record['success'], isFalse);
  });

  test('rejects malformed or unexpected persisted documents', () async {
    final cases = <String, Object>{
      'invalid JSON': '{"version":1,"records":[',
      'unknown version': {'version': 2, 'records': <Object>[]},
      'unknown top-level field': {
        'version': 1,
        'records': <Object>[],
        'extra': true,
      },
      'unknown record field': {
        'version': 1,
        'records': [
          {..._rawRecord(DateTime.utc(2026), 'model'), 'extra': true},
        ],
      },
      'non-UTC timestamp': {
        'version': 1,
        'records': [
          {
            ..._rawRecord(DateTime.utc(2026), 'model'),
            'timestamp': '2026-01-01T00:00:00',
          },
        ],
      },
      'wrong record type': {
        'version': 1,
        'records': ['not-an-object'],
      },
    };
    for (final entry in cases.entries) {
      File('${root.path}/usage.json').writeAsStringSync(
        entry.value is String ? entry.value as String : jsonEncode(entry.value),
      );
      await expectLater(
        repository.summarize(period: UsagePeriod.all),
        throwsFormatException,
        reason: entry.key,
      );
    }

    File('${root.path}/usage.json')
        .writeAsStringSync('{"version":1,"version":1,"records":[]}');
    await expectLater(
      repository.summarize(period: UsagePeriod.all),
      throwsFormatException,
      reason: 'duplicate key',
    );
  });

  test('domain model rejects unsafe identifiers and counters', () {
    final valid = <String, Object?>{
      'timestamp': DateTime.utc(2026),
      'modelId': 'model',
      'protocol': UsageProtocol.other,
      'estimatedInputTokens': 0,
      'estimatedOutputTokens': 0,
      'durationMilliseconds': 0,
      'success': true,
    };
    for (final override in <Map<String, Object?>>[
      {'modelId': ' '},
      {'modelId': 'line\nbreak'},
      {'modelId': 'x' * 257},
      {'estimatedInputTokens': -1},
      {'estimatedOutputTokens': -1},
      {'durationMilliseconds': -1},
      {'estimatedInputTokens': 0x80000000},
      {'estimatedOutputTokens': 0x80000000},
      {'durationMilliseconds': 0x80000000},
    ]) {
      final values = {...valid, ...override};
      expect(
        () => UsageRecord(
          timestamp: values['timestamp']! as DateTime,
          modelId: values['modelId']! as String,
          protocol: values['protocol']! as UsageProtocol,
          estimatedInputTokens: values['estimatedInputTokens']! as int,
          estimatedOutputTokens: values['estimatedOutputTokens']! as int,
          durationMilliseconds: values['durationMilliseconds']! as int,
          success: values['success']! as bool,
        ),
        throwsArgumentError,
        reason: override.keys.single,
      );
    }
  });
}

LocalUsageStatsRepository _repository(
  Directory root,
  SqliteNamespaceStore store,
) => LocalUsageStatsRepository(
  document: AtomicDocumentFile(
    fileName: 'usage.json',
    maxBytes: LocalUsageStatsRepository.maxBytes,
    documentsDirectory: () async => root,
  ),
  store: store,
);

/// 每次写入时间严格递增，等时间戳记录按接收顺序排列。
InMemorySqliteDocumentStore _store() {
  var tick = 0;
  return InMemorySqliteDocumentStore(
    now: () => DateTime.utc(2026).add(Duration(microseconds: tick++)),
  );
}

UsageRecord _usage(
  DateTime timestamp, {
  required String modelId,
  UsageProtocol protocol = UsageProtocol.openAi,
  int estimatedInputTokens = 1,
  int estimatedOutputTokens = 1,
  int durationMilliseconds = 1,
  bool success = true,
}) => UsageRecord(
  timestamp: timestamp,
  modelId: modelId,
  protocol: protocol,
  estimatedInputTokens: estimatedInputTokens,
  estimatedOutputTokens: estimatedOutputTokens,
  durationMilliseconds: durationMilliseconds,
  success: success,
);

Map<String, Object> _rawRecord(DateTime timestamp, String modelId) => {
  'timestamp': timestamp.toUtc().toIso8601String(),
  'modelId': modelId,
  'protocol': UsageProtocol.other.name,
  'estimatedInputTokens': 1,
  'estimatedOutputTokens': 1,
  'durationMilliseconds': 1,
  'success': true,
};

/// 按仓库的排序规则读出已提交记录：时间戳、接收时间、键；不含迁移标记。
Future<List<Object?>> _stored(SqliteNamespaceStore store) async {
  final rows = (await store.readNamespace(LocalUsageStatsRepository.namespace))
      .where((row) => row.key != 'legacy-json-v1')
      .toList()
    ..sort((a, b) {
      final time = (a.document['timestamp'] as String).compareTo(
        b.document['timestamp'] as String,
      );
      if (time != 0) return time;
      final receipt = a.updatedAt.compareTo(b.updatedAt);
      return receipt == 0 ? a.key.compareTo(b.key) : receipt;
    });
  return [for (final row in rows) row.document];
}

void _writeLedger(Directory root, List<Map<String, Object>> records) {
  File('${root.path}/usage.json')
      .writeAsStringSync(jsonEncode({'version': 1, 'records': records}));
}
