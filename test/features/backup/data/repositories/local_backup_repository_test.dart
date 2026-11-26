// 验证真实后台备份流程、跨分区预校验与失败回滚、凭据保护及临时文件清理。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_backup_documents.dart';
import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/features/backup/data/repositories/local_backup_repository.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import 'package:nyx/features/backup/domain/backup_repository.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_exchange.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_store.dart';
import 'package:nyx/features/personas/data/services/persona_library_mapper.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';

import '../../../../support/backup_fixture.dart';
import '../../../../support/model_backup_fixture.dart';

final class _Platform implements BackupDocumentsPlatform {
  List<int>? input;
  List<int>? saved;
  String? savedName;
  bool cancelSave = false;
  Completer<void>? picking;
  Completer<void>? saving;
  Completer<void>? saveStarted;
  @override
  Future<bool> pick({required String destinationPath}) async {
    await picking?.future;
    final bytes = input;
    if (bytes == null) {
      return false;
    }
    await File(destinationPath).writeAsBytes(bytes);
    return true;
  }
  @override
  Future<LocalDocumentSaveResult> save({required String sourcePath, required String suggestedName}) async {
    savedName = suggestedName;
    saveStarted?.complete();
    await saving?.future;
    saved = await File(sourcePath).readAsBytes();
    return cancelSave ? LocalDocumentSaveResult.cancelled : LocalDocumentSaveResult.saved;
  }
}

List<int> _personas(String name) => PersonaLibraryMapper.encode(PersonaLibrary(
  personas: [Persona(id: 'traveler', name: name, description: '合成描述')], defaultPersonaId: 'traveler',
));

void main() {
  late Directory root;
  late Directory docs;
  late Directory cache;
  late _Platform platform;
  late BackupMemorySecureStore secure;
  late LocalBackupRepository repository;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-backup-repository-');
    docs = await Directory('${root.path}/documents').create();
    final support = await Directory('${root.path}/support').create();
    cache = await Directory('${root.path}/cache').create();
    platform = _Platform();
    secure = BackupMemorySecureStore();
    repository = LocalBackupRepository(secureStore: secure, platform: platform,
      documentsDirectory: () async => docs, supportDirectory: () async => support, cacheDirectory: () async => cache);
  });
  tearDown(() async {
    platform.input = null;
    platform.picking = null;
    await repository.pickAndPreview();
    repository.dispose();
    await root.delete(recursive: true);
  });

  test('export, preview and whole-section restore preserve secret and clean workspaces', () async {
    final personaFile = await File('${docs.path}/nyx-personas.json').writeAsBytes(_personas('备份人设'));
    final models = ModelConfigurationStore(secure);
    await models.commit(backupConfiguration(), expectedRevision: 0);
    final usage = await repository.measure();
    expect(usage.map((u) => u.section), BackupSection.values);
    expect(usage.firstWhere((u) => u.section == BackupSection.personas).byteCount, await personaFile.length());
    final prepared = await repository.prepareExport({BackupSection.personas, BackupSection.models});
    expect(await prepared.save(), BackupExportOutcome.saved);
    await prepared.discard();
    expect(platform.savedName, matches(RegExp(r'^nyx-backup-\d{8}-\d{6}\.zip$')));
    expect(utf8.decode(platform.saved!, allowMalformed: true), isNot(contains('synthetic-secret')));
    expect(await cache.list().toList(), isEmpty);
    await personaFile.writeAsBytes(_personas('本机人设'));
    platform.input = platform.saved;
    final preview = await repository.pickAndPreview();
    expect(preview!.availableSections, {BackupSection.personas, BackupSection.models});
    expect(await personaFile.readAsBytes(), _personas('本机人设'));
    expect(await repository.restore({BackupSection.personas, BackupSection.models}), isTrue);
    expect(await personaFile.readAsBytes(), _personas('备份人设'));
    expect((await models.load()).providers.single.apiKey, 'synthetic-secret');
    expect(await cache.list().toList(), isEmpty);
    expect(await repository.restore({BackupSection.personas}), isFalse);
  });

  test('any selected invalid partition aborts before changing valid partitions', () async {
    final personaFile = await File('${docs.path}/nyx-personas.json').writeAsBytes(_personas('本机人设'));
    platform.input = backupZip({
      'sections/personas/nyx-personas.json': _personas('备份人设'),
      'sections/resources/chat-resource-catalog.json': utf8.encode('{}'),
    });
    await repository.pickAndPreview();
    await expectLater(repository.restore({BackupSection.personas, BackupSection.resources}),
      throwsA(isA<BackupFailure>().having((e) => e.kind, 'kind', BackupFailureKind.corrupted)));
    expect(await personaFile.readAsBytes(), _personas('本机人设'));
    // The valid staged partition is still available for a narrower restore.
    expect(await repository.restore({BackupSection.personas}), isTrue);
    expect(await personaFile.readAsBytes(), _personas('备份人设'));
  });

  test('encrypted-store failure rolls back previously published filesystem sections', () async {
    final personaFile = await File('${docs.path}/nyx-personas.json').writeAsBytes(_personas('本机人设'));
    final models = ModelConfigurationStore(secure);
    await models.commit(backupConfiguration(), expectedRevision: 0);
    platform.input = backupZip({
      'sections/personas/nyx-personas.json': _personas('备份人设'),
      'sections/models/configuration.json': utf8.encode(ModelConfigurationExchange.encodeBackup(
        backupConfiguration(key: '', baseUrl: 'https://restored.invalid/v1'))),
    });
    await repository.pickAndPreview();
    secure.failAfterNextWrite = true;
    await expectLater(repository.restore({BackupSection.personas, BackupSection.models}), throwsA(isA<BackupFailure>()));
    expect(await personaFile.readAsBytes(), _personas('本机人设'));
    expect((await models.load()).providers.single.apiKey, 'synthetic-secret');
    // Retry proves rollback also returned published files to their stage slots.
    expect(await repository.restore({BackupSection.personas, BackupSection.models}), isTrue);
    expect((await models.load()).providers.single.apiKey, isEmpty);
  });

  test('cancel, corrupt preview and busy discard clean cache without races', () async {
    expect(await repository.pickAndPreview(), isNull);
    expect(await cache.list().toList(), isEmpty);
    platform.input = utf8.encode('not a backup');
    await expectLater(repository.pickAndPreview(), throwsA(isA<BackupFailure>()));
    expect(await cache.list().toList(), isEmpty);
    platform.input = null;
    platform.picking = Completer<void>();
    final pending = repository.pickAndPreview();
    await expectLater(repository.measure(), throwsA(isA<BackupFailure>().having((e) => e.kind, 'kind', BackupFailureKind.busy)));
    repository.discardPreview();
    platform.picking!.complete();
    expect(await pending, isNull);
    expect(await cache.list().toList(), isEmpty);
    platform.cancelSave = true;
    final prepared = await repository.prepareExport({BackupSection.personas});
    expect(await prepared.save(), BackupExportOutcome.cancelled);
    await prepared.discard();
    expect(await cache.list().toList(), isEmpty);
  });

  test('prepared archive survives platform wait and discard is idempotent', () async {
    platform.saving = Completer<void>();
    platform.saveStarted = Completer<void>();
    final prepared = await repository.prepareExport({BackupSection.personas});
    final saving = prepared.save();
    await platform.saveStarted!.future;
    final busy = throwsA(isA<BackupFailure>().having(
      (failure) => failure.kind, 'kind', BackupFailureKind.busy,
    ));
    await expectLater(prepared.discard(), busy);
    await expectLater(repository.cleanupExports(), busy);
    expect(await cache.list().toList(), isNotEmpty);
    platform.saving!.complete();
    expect(await saving, BackupExportOutcome.saved);
    final firstDiscard = prepared.discard();
    final secondDiscard = prepared.discard();
    expect(identical(firstDiscard, secondDiscard), isTrue);
    await Future.wait([firstDiscard, secondDiscard]);
    await prepared.discard();
    expect(await cache.list().toList(), isEmpty);
    await expectLater(prepared.save(), busy);
  });

  test('root can clean a prepared archive after repository disposal', () async {
    // Use a second repository so the shared fixture can still clean its preview.
    final other = LocalBackupRepository(
      secureStore: secure,
      platform: platform,
      documentsDirectory: () async => docs,
      supportDirectory: () async => Directory('${root.path}/support'),
      cacheDirectory: () async => cache,
    );
    await other.prepareExport({BackupSection.personas});
    other.dispose();
    await other.cleanupExports();
    expect(await cache.list().toList(), isEmpty);
  });
}
