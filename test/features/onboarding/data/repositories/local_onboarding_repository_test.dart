// 验证首次引导完成标记持久化且不修改角色、图片或缓存文件。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/onboarding/data/repositories/local_onboarding_repository.dart';

void main() {
  test('同长度非法编码标记可修复，并发完成只保留一个完成标记', () async {
    final directory = await Directory.systemTemp.createTemp('nyx-onboarding-');
    addTearDown(() => directory.delete(recursive: true));
    final root = await Directory.fromUri(directory.uri.resolve('app-state-v1/'))
        .create();
    final marker = File.fromUri(root.uri.resolve('onboarding-completed'));
    await marker.writeAsBytes(List.filled('nyx-onboarding-v1\n'.length, 255));
    final repository = LocalOnboardingRepository(
      documentsDirectory: () async => directory,
    );
    expect(await repository.hasCompleted(), isFalse);
    await Future.wait(List.generate(8, (_) => repository.markCompleted()));
    expect(await repository.hasCompleted(), isTrue);
    expect(await marker.readAsString(), 'nyx-onboarding-v1\n');
    expect(await root.list().toList(), hasLength(1));
  });

  test(
    'new documents show onboarding and completion survives reopening',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'nyx-onboarding-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final repository = LocalOnboardingRepository(
        documentsDirectory: () async => directory,
      );

      expect(await repository.hasCompleted(), isFalse);
      expect(
        await directory.list().toList(),
        isEmpty,
        reason: 'A startup read does not create files',
      );
      await repository.markCompleted();
      final reopened = LocalOnboardingRepository(
        documentsDirectory: () async => directory,
      );
      expect(await reopened.hasCompleted(), isTrue);
      await reopened.markCompleted();
      final entries = await Directory.fromUri(
        directory.uri.resolve('app-state-v1/'),
      ).list().toList();
      expect(entries, hasLength(1), reason: 'No staging files remain');
    },
  );

  test('completion does not modify cards, images or cache', () async {
    final directory = await Directory.systemTemp.createTemp(
      'nyx-onboarding-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final cards = await Directory.fromUri(
      directory.uri.resolve('characters-v1/test/'),
    ).create(recursive: true);
    final document = File.fromUri(cards.uri.resolve('card.json'));
    final portrait = File.fromUri(cards.uri.resolve('portrait.png'));
    await document.writeAsString('{"synthetic":"card"}');
    await portrait.writeAsBytes([1, 2, 3, 4]);
    final cache = await Directory.fromUri(directory.uri.resolve('cache/'))
        .create();
    final cached = File.fromUri(cache.uri.resolve('temporary'));
    await cached.writeAsString('temporary-data');
    final repository = LocalOnboardingRepository(
      documentsDirectory: () async => directory,
    );

    await repository.markCompleted();
    expect(await document.readAsString(), '{"synthetic":"card"}');
    expect(await portrait.readAsBytes(), orderedEquals([1, 2, 3, 4]));
    expect(await cached.readAsString(), 'temporary-data');
    await cache.delete(recursive: true);
    expect(
      await repository.hasCompleted(),
      isTrue,
      reason: 'Completion is not a cache file',
    );
  });

  test('invalid or partial completion marker still shows onboarding', () async {
    final directory = await Directory.systemTemp.createTemp(
      'nyx-onboarding-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final root = await Directory.fromUri(directory.uri.resolve('app-state-v1/'))
        .create();
    final marker = File.fromUri(root.uri.resolve('onboarding-completed'));
    await marker.writeAsString('partial');
    final repository = LocalOnboardingRepository(
      documentsDirectory: () async => directory,
    );
    expect(await repository.hasCompleted(), isFalse);
    await repository.markCompleted();
    expect(await repository.hasCompleted(), isTrue);
  });

  test('failed write is reported instead of claiming completion', () async {
    final directory = await Directory.systemTemp.createTemp(
      'nyx-onboarding-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    await File.fromUri(directory.uri.resolve('app-state-v1'))
        .writeAsString('blocked');
    final repository = LocalOnboardingRepository(
      documentsDirectory: () async => directory,
    );
    await expectLater(
      repository.markCompleted(),
      throwsA(isA<FileSystemException>()),
    );
  });
}
