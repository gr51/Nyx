// 验证人设备份原样保留旧文档，跳过坏文档并支持空分区清除与回滚。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/personas/data/services/persona_backup_participant.dart';
import 'package:nyx/features/personas/data/services/persona_library_mapper.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';

void main() {
  late Directory root;
  setUp(() async { root = await Directory.systemTemp.createTemp('nyx-persona-backup-'); });
  tearDown(() async { await root.delete(recursive: true); });

  test('snapshot preserves mapper bytes and empty replacement can roll back', () async {
    final documents = await Directory('${root.path}/documents').create();
    final stage = await Directory('${root.path}/stage').create();
    final source = File('${documents.path}/${PersonaBackupParticipant.fileName}');
    final bytes = PersonaLibraryMapper.encode(PersonaLibrary());
    await source.writeAsBytes(bytes);
    final participant = PersonaBackupParticipant(documents);
    final collection = await participant.collect(stage);
    expect(collection.skippedEntries, 0);
    expect(await File('${stage.path}/${PersonaBackupParticipant.fileName}').readAsBytes(), bytes);
    final empty = await Directory('${root.path}/empty').create();
    final commit = await participant.publish(empty, Directory('${root.path}/rollback'));
    expect(await source.exists(), isFalse);
    await commit.rollback();
    expect(await source.readAsBytes(), bytes);
  });

  test('invalid document is counted and never copied into export', () async {
    await File('${root.path}/${PersonaBackupParticipant.fileName}').writeAsString('{}');
    final stage = await Directory('${root.path}/stage').create();
    final result = await PersonaBackupParticipant(root).collect(stage);
    expect(result.skippedEntries, 1);
    expect(result.files, isEmpty);
  });

  test('restore and rollback move the persona data and default as one document', () async {
    final documents = await Directory('${root.path}/documents').create();
    final stage = await Directory('${root.path}/stage').create();
    final source = File('${documents.path}/${PersonaBackupParticipant.fileName}');
    final original = PersonaLibrary(personas: const [Persona(id: 'old', name: '旧人设')],
      defaultPersonaId: 'old', revision: 8);
    final replacement = PersonaLibrary(personas: const [Persona(id: 'new', name: '👩‍🚀新身份')],
      defaultPersonaId: 'new', revision: 2);
    final bytes = PersonaLibraryMapper.encode(original);
    await source.writeAsBytes(bytes);
    await File('${stage.path}/${PersonaBackupParticipant.fileName}')
      .writeAsBytes(PersonaLibraryMapper.encode(replacement));
    final participant = PersonaBackupParticipant(documents);
    final commit = await participant.publish(stage, Directory('${root.path}/rollback'));
    final restored = PersonaLibraryMapper.decode(await source.readAsBytes());
    expect(restored.defaultPersonaId, 'new');
    expect(restored.resolve('old')!.name, '👩‍🚀新身份');
    expect(restored.revision, 2);
    await commit.rollback();
    expect(await source.readAsBytes(), bytes);
    final rolledBack = PersonaLibraryMapper.decode(await source.readAsBytes());
    expect(rolledBack.resolve('new')!.id, 'old');
  });

  test('invalid staged default never changes the current persona document', () async {
    final documents = await Directory('${root.path}/documents').create();
    final stage = await Directory('${root.path}/stage').create();
    final source = File('${documents.path}/${PersonaBackupParticipant.fileName}');
    final bytes = PersonaLibraryMapper.encode(PersonaLibrary(
      personas: const [Persona(id: 'old', name: '旧人设')], defaultPersonaId: 'old',
    ));
    await source.writeAsBytes(bytes);
    await File('${stage.path}/${PersonaBackupParticipant.fileName}').writeAsString(
      '{"version":1,"revision":1,"defaultPersonaId":"missing","personas":[]}',
    );
    await expectLater(PersonaBackupParticipant(documents).publish(
      stage, Directory('${root.path}/rollback'),
    ), throwsA(isA<Exception>()));
    expect(await source.readAsBytes(), bytes);
  });
}
