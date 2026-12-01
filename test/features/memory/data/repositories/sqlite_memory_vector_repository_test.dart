// 验证 SQLite 向量 BLOB 往返、会话隔离、维度事务和索引失效代次。
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/memory/data/repositories/sqlite_memory_vector_repository.dart';
import 'package:nyx/features/memory/data/services/memory_vector_codec.dart';
import 'package:nyx/features/memory/domain/repositories/memory_vector_repository.dart';

import '../../support/memory_vector_fixtures.dart';

void main() {
  late SqliteMemoryVectorRepository repository;
  setUp(() {
    repository = SqliteMemoryVectorRepository.withExecutor(
      NativeDatabase.memory(),
    );
  });
  tearDown(() => repository.close());

  test('片段、元数据、Float32 BLOB 和哈希完整往返，模型及会话隔离', () async {
    final state = await repository.reset('a', model: 'fake/model-a');
    await repository.upsert('a', [
      vectorRecord('one', vector: [.25, -.5]),
    ]);
    await repository.finish('a', removed: {}, epoch: state.epoch);
    final rows = await repository.loadVectors(
      'a',
      model: 'fake/model-a',
      dims: 2,
    );
    expect(rows.single.vector, [.25, -.5]);
    expect(rows.single.chunk.text, '合成旧记录');
    expect(rows.single.chunk.source.id, 'source-one');
    expect(await repository.loadHashes('a'), {'one': 'hash-合成旧记录'});
    expect((await repository.loadState('a'))!.needsRebuild, isFalse);
    expect(await repository.loadVectors('a', model: 'other', dims: 2), isEmpty);
    expect(
      await repository.loadVectors('a', model: 'fake/model-a', dims: 3),
      isEmpty,
    );
    expect(await repository.loadState('b'), isNull);
    expect(await repository.loadHashes('b'), isEmpty);
  });

  test('维度不一致使整个写入事务回滚', () async {
    await repository.reset('a', model: 'fake/model-a');
    await expectLater(
      repository.upsert('a', [
        vectorRecord('ok'),
        vectorRecord('wrong', vector: [1, 0, 0]),
      ]),
      throwsA(isA<MemoryVectorDimensionMismatch>()),
    );
    expect(await repository.loadHashes('a'), isEmpty);
    expect((await repository.loadState('a'))!.dims, 0);
  });

  test('过期 finish 不删除新代次数据，也不清除重建标记', () async {
    final old = await repository.reset('a', model: 'fake/model-a');
    await repository.upsert('a', [vectorRecord('one')]);
    await repository.markStale('a');
    await repository.finish('a', removed: {'one'}, epoch: old.epoch);
    expect(await repository.loadHashes('a'), contains('one'));
    final current = (await repository.loadState('a'))!;
    expect(current.needsRebuild, isTrue);
    await repository.finish('a', removed: {'one'}, epoch: current.epoch);
    expect(await repository.loadHashes('a'), isEmpty);
    expect((await repository.loadState('a'))!.needsRebuild, isFalse);
  });

  test('模型 reset 清空旧片段且全局失效覆盖所有会话', () async {
    for (final id in ['a', 'b']) {
      final state = await repository.reset(id, model: 'fake/model-a');
      await repository.upsert(id, [vectorRecord('one')]);
      await repository.finish(id, removed: {}, epoch: state.epoch);
    }
    await repository.markAllStale();
    expect((await repository.loadState('a'))!.needsRebuild, isTrue);
    expect((await repository.loadState('b'))!.needsRebuild, isTrue);
    final reset = await repository.reset('a', model: 'fake/model-b');
    expect(reset.model, 'fake/model-b');
    expect(reset.dims, 0);
    expect(await repository.loadHashes('a'), isEmpty);
  });

  test('落盘关闭后重新打开仍保留向量，close 可重复调用', () async {
    final directory = await Directory.systemTemp.createTemp('nyx-vector-test-');
    final file = File('${directory.path}/vectors.sqlite');
    var disk = SqliteMemoryVectorRepository.withExecutor(NativeDatabase(file));
    try {
      final state = await disk.reset('disk', model: 'fake/model-a');
      await disk.upsert('disk', [vectorRecord('saved')]);
      await disk.finish('disk', removed: {}, epoch: state.epoch);
      await disk.close();
      await disk.close();
      disk = SqliteMemoryVectorRepository.withExecutor(NativeDatabase(file));
      expect(
        (await disk.loadVectors(
          'disk',
          model: 'fake/model-a',
          dims: 2,
        )).single.chunk.id,
        'saved',
      );
    } finally {
      await disk.close();
      await directory.delete(recursive: true);
    }
  });

  test('向量 codec 拒绝错误字节数和非有限值', () {
    expect(MemoryVectorCodec.decode(Uint8List(3), 1), isNull);
    final bytes = MemoryVectorCodec.encode(Float32List.fromList([double.nan]));
    expect(MemoryVectorCodec.decode(bytes, 1), isNull);
    expect(MemoryVectorCodec.decode(Uint8List(0), 0), isNull);
  });
}
