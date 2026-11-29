// 验证记忆默认值和各版本会话侧车的原样备份、完整替换与失败输入拒绝。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/memory/data/services/memory_backup_participant.dart';
import 'package:nyx/features/memory/data/services/memory_mapper.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/models/memory_settings.dart';

void main() {
  late Directory root;
  late Directory documents;
  late Directory stage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-memory-backup-');
    documents = await Directory('${root.path}/documents').create();
    stage = await Directory('${root.path}/stage').create();
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('settings and v1/v2 session bytes roundtrip and rollback completely', () async {
    const settings = MemorySettings(shortTermLimit: 0, longTermEnabled: true);
    final settingsBytes = MemoryMapper.encodeSettings(settings);
    final sessionBytes = MemoryMapper.encodeEntries('session-one', [
      MemoryEntry(
        id: 'memory-one',
        content: '记忆内容',
        createdAt: DateTime.utc(2026, 11, 29),
        enabled: false,
        turnRange: (from: 'turn-one', to: 'turn-two'),
      ),
    ], injectionSettings: const MemoryInjectionSettings(
      longTermEnabled: true,
      capacity: 0,
      injectionDepth: 0,
      injectionRole: PromptRole.user,
    ));
    final legacyBytes = MemoryMapper.encodeEntries('session-legacy', []);
    final settingsFile = File('${documents.path}/${MemoryMapper.settingsFileName}');
    final sessionFile = File('${documents.path}/${MemoryMapper.sessionFileName('session-one')}');
    final legacyFile = File('${documents.path}/${MemoryMapper.sessionFileName('session-legacy')}');
    await settingsFile.writeAsBytes(settingsBytes);
    await sessionFile.writeAsBytes(sessionBytes);
    await legacyFile.writeAsBytes(legacyBytes);
    final unrelated = await File('${documents.path}/unrelated.json').writeAsString('keep');
    final participant = MemoryBackupParticipant(
      documents,
      sessionNames: await MemoryBackupParticipant.listSessions(documents),
    );

    final collection = await participant.collect(stage);
    expect(collection.skippedEntries, 0);
    expect(collection.files.map((file) => file.relativePath), unorderedEquals([
      MemoryMapper.settingsFileName,
      MemoryMapper.sessionFileName('session-one'),
      MemoryMapper.sessionFileName('session-legacy'),
    ]));
    await participant.validate(stage);
    await settingsFile.writeAsString('previous settings');
    await sessionFile.writeAsString('previous entries');
    await legacyFile.delete();
    final localOnly = await File(
      '${documents.path}/${MemoryMapper.sessionFileName('session-local')}',
    ).writeAsString('local-only entries');

    // Publish discovers both live and staged sidecars, even with no cached names.
    final commit = await MemoryBackupParticipant(documents).publish(
      stage,
      Directory('${root.path}/rollback'),
    );
    expect(await settingsFile.readAsBytes(), settingsBytes);
    expect(await sessionFile.readAsBytes(), sessionBytes);
    expect(await legacyFile.readAsBytes(), legacyBytes);
    expect(await localOnly.exists(), isFalse);
    expect(await unrelated.readAsString(), 'keep');
    final restored = MemoryMapper.decodeSession(await sessionFile.readAsBytes(), 'session-one');
    expect(restored.entries.single.content, '记忆内容');
    expect(restored.entries.single.enabled, isFalse);
    expect(restored.injectionSettings!.capacity, 0);
    expect(restored.injectionSettings!.injectionDepth, 0);

    await commit.rollback();
    expect(await settingsFile.readAsString(), 'previous settings');
    expect(await sessionFile.readAsString(), 'previous entries');
    expect(await legacyFile.exists(), isFalse);
    expect(await localOnly.readAsString(), 'local-only entries');
    expect(await unrelated.readAsString(), 'keep');
  });

  test('empty memory partition deletes settings and all current sidecars reversibly', () async {
    final settings = await File('${documents.path}/${MemoryMapper.settingsFileName}')
        .writeAsBytes(MemoryMapper.encodeSettings(const MemorySettings()));
    final session = await File('${documents.path}/${MemoryMapper.sessionFileName('one')}')
        .writeAsBytes(MemoryMapper.encodeEntries('one', []));
    final unrelated = await File('${documents.path}/nyx-session-memory-v1-invalid%name.json')
        .writeAsString('not a memory session');
    final participant = MemoryBackupParticipant(documents);
    await participant.validate(stage);
    final commit = await participant.publish(stage, Directory('${root.path}/rollback'));
    expect(await settings.exists(), isFalse);
    expect(await session.exists(), isFalse);
    expect(await unrelated.exists(), isTrue);
    await commit.rollback();
    expect(await settings.exists(), isTrue);
    expect(await session.exists(), isTrue);
  });

  test('duplicate JSON fields and filename/session mismatches fail before publish', () async {
    final duplicate = utf8.decode(MemoryMapper.encodeSettings(const MemorySettings()))
        .replaceFirst('"version":1', '"version":1,"version":1');
    final settings = await File('${documents.path}/${MemoryMapper.settingsFileName}')
        .writeAsString(duplicate);
    final wrongSession = await File('${documents.path}/${MemoryMapper.sessionFileName('one')}')
        .writeAsBytes(MemoryMapper.encodeEntries('other', []));
    final participant = MemoryBackupParticipant(
      documents,
      sessionNames: [MemoryMapper.sessionFileName('one')],
    );
    final collection = await participant.collect(stage);
    expect(collection.files, isEmpty);
    expect(collection.skippedEntries, 2);
    await File('${stage.path}/${MemoryMapper.settingsFileName}').writeAsString(duplicate);
    await expectLater(participant.validate(stage), throwsA(isA<FormatException>()));
    await File('${stage.path}/${MemoryMapper.settingsFileName}').delete();
    await File('${stage.path}/${MemoryMapper.sessionFileName('one')}')
        .writeAsBytes(MemoryMapper.encodeEntries('other', []));
    await expectLater(participant.validate(stage), throwsA(isA<FormatException>()));
    expect(await settings.readAsString(), duplicate);
    expect(await wrongSession.readAsBytes(), MemoryMapper.encodeEntries('other', []));
  });
}
