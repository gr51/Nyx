// 验证完整备份清单、会话原样恢复与损坏分区原子性。
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_backup_documents.dart';
import 'package:nyx/core/platform/local_document_save.dart';
import 'package:nyx/features/backup/data/services/backup_manifest_codec.dart';
import 'package:nyx/features/backup/data/repositories/local_backup_repository.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import 'package:nyx/features/backup/domain/backup_repository.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_store.dart';
import 'package:nyx/features/personas/data/services/persona_library_mapper.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';

import '../../support/backup_fixture.dart';
import '../../support/chat_session_storage_fixture.dart';
import '../../support/model_backup_fixture.dart';

final class _Documents implements BackupDocumentsPlatform {
  List<int>? input;
  List<int>? saved;

  @override
  Future<bool> pick({required String destinationPath}) async {
    final bytes = input;
    if (bytes == null) return false;
    await File(destinationPath).writeAsBytes(bytes, flush: true);
    return true;
  }

  @override
  Future<LocalDocumentSaveResult> save({
    required String sourcePath,
    required String suggestedName,
  }) async {
    saved = await File(sourcePath).readAsBytes();
    return LocalDocumentSaveResult.saved;
  }
}

List<int> _personas(String name) => PersonaLibraryMapper.encode(
  PersonaLibrary(
    personas: [Persona(id: 'traveler', name: name, description: '合成描述')],
    defaultPersonaId: 'traveler',
  ),
);

void main() {
  late Directory root;
  late Directory documents;
  late Directory support;
  late Directory cache;
  late _Documents platform;
  late BackupMemorySecureStore secure;
  late LocalBackupRepository repository;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-full-backup-');
    documents = await Directory('${root.path}/documents').create();
    support = await Directory('${root.path}/support').create();
    cache = await Directory('${root.path}/cache').create();
    platform = _Documents();
    secure = BackupMemorySecureStore();
    repository = LocalBackupRepository(
      secureStore: secure,
      platform: platform,
      documentsDirectory: () async => documents,
      supportDirectory: () async => support,
      cacheDirectory: () async => cache,
    );
  });

  tearDown(() async {
    platform.input = null;
    await repository.pickAndPreview();
    repository.dispose();
    await root.delete(recursive: true);
  });

  test('legacy retired metadata remains checksum-verified and cannot be selected/restored', () async {
    final snapshot = storageSnapshot(id: 'session-legacy-backup');
    final sessionPath =
        'sections/sessions/chat-sessions-v1/${snapshot.id}.json';
    const retiredPath = 'sections/compatibility/opaque.json';
    final sessionBytes = ChatSessionMapper.encodeBytes(snapshot);
    final retiredBytes = utf8.encode('untrusted opaque legacy payload');
    final contents = <String, List<int>>{
      sessionPath: sessionBytes,
      retiredPath: retiredBytes,
    };
    final raw = manifestJson(
      backupManifest({sessionPath: sessionBytes}, version: 1),
    );
    (raw['files'] as List).add({
      'path': retiredPath,
      'bytes': retiredBytes.length,
      'sha256': sha256.convert(retiredBytes).toString(),
    });
    (raw['sections'] as List).add({
      'name': 'compatibility',
      'entryCount': 1,
      'byteCount': retiredBytes.length,
    });
    final manifest = BackupManifestCodec.decode(utf8.encode(jsonEncode(raw)));
    expect(manifest.archiveVersion, 1);
    platform.input = backupZip(contents, manifest: manifest);
    final preview = await repository.pickAndPreview();
    expect(preview!.availableSections, {BackupSection.sessions});
    expect(preview.containsRetiredCompatibility, isTrue);
    final localSession = File(
      '${documents.path}/chat-sessions-v1/${snapshot.id}.json',
    )..createSync(recursive: true);
    await localSession.writeAsString('local session');
    expect(await repository.restore({BackupSection.sessions}), isTrue);
    expect(await localSession.readAsBytes(), sessionBytes);
    expect(
      await Directory('${documents.path}/compatibility').exists(),
      isFalse,
    );
    expect(
      await Directory('${documents.path}/compatibility-v1').exists(),
      isFalse,
    );
  });

  test('全分区清单可恢复会话与人设，且不重放消息内容', () async {
    final personaFile = await File('${documents.path}/nyx-personas.json')
        .writeAsBytes(_personas('备份人设'));
    final snapshot = storageSnapshot();
    final sessionBytes = ChatSessionMapper.encodeBytes(snapshot);
    final sessionFile = File(
      '${documents.path}/chat-sessions-v1/${snapshot.id}.json',
    )..createSync(recursive: true);
    await sessionFile.writeAsBytes(sessionBytes, flush: true);

    await ModelConfigurationStore(secure)
        .commit(backupConfiguration(), expectedRevision: 0);

    final prepared = await repository.prepareExport(
      BackupSection.values.toSet(),
    );
    expect(await prepared.save(), BackupExportOutcome.saved);
    await prepared.discard();
    platform.input = platform.saved;
    final preview = await repository.pickAndPreview();
    expect(preview!.availableSections, BackupSection.values.toSet());

    await personaFile.writeAsBytes(_personas('本机人设'));
    await sessionFile.writeAsBytes(utf8.encode('本机会话'));
    expect(
      await repository.restore({
        BackupSection.personas,
        BackupSection.sessions,
      }),
      isTrue,
    );
    expect(await personaFile.readAsBytes(), _personas('备份人设'));
    expect(await sessionFile.readAsBytes(), sessionBytes);
    expect(await cache.list().toList(), isEmpty);
  });

  test('坏分区在预校验阶段失败，不发布任何已通过分区', () async {
    final personaFile = await File('${documents.path}/nyx-personas.json')
        .writeAsBytes(_personas('本机人设'));
    platform.input = backupZip({
      'sections/personas/nyx-personas.json': _personas('备份人设'),
      'sections/resources/chat-resource-catalog.json': utf8.encode('{}'),
    });
    await repository.pickAndPreview();

    await expectLater(
      repository.restore({BackupSection.personas, BackupSection.resources}),
      throwsA(
        isA<BackupFailure>().having(
          (error) => error.kind,
          'kind',
          BackupFailureKind.corrupted,
        ),
      ),
    );
    expect(await personaFile.readAsBytes(), _personas('本机人设'));
    expect(await repository.restore({BackupSection.personas}), isTrue);
    expect(await personaFile.readAsBytes(), _personas('备份人设'));
  });
}
