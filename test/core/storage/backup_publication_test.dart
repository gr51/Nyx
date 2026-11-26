// 用真实临时目录覆盖分区换入、删除语义、逆序回滚及中途失败的自动回滚。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/backup_publication.dart';

void main() {
  late Directory root;
  late Directory stage;
  late Directory rollback;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-backup-publication-');
    stage = await Directory('${root.path}/stage').create();
    rollback = Directory('${root.path}/rollback');
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  BackupReplacement replacement(String name) => BackupReplacement(
    staged: File('${stage.path}/$name'),
    destination: File('${root.path}/$name'),
    kind: BackupReplacementKind.file,
  );

  test('replacement and deletion remain reversible until finalize', () async {
    await File('${root.path}/a').writeAsString('old a');
    await File('${root.path}/b').writeAsString('old b');
    await File('${stage.path}/a').writeAsString('new a');
    final commit = await BackupPublication(
      stageRoot: stage,
      rollbackRoot: rollback,
      replacements: [replacement('a'), replacement('b')],
    ).publish();
    expect(await File('${root.path}/a').readAsString(), 'new a');
    expect(await File('${root.path}/b').exists(), isFalse);
    await commit.rollback();
    await commit.rollback();
    expect(await File('${root.path}/a').readAsString(), 'old a');
    expect(await File('${root.path}/b').readAsString(), 'old b');
    expect(await File('${stage.path}/a').readAsString(), 'new a');
  });

  test('later destination type failure rolls back earlier replacements', () async {
    await File('${root.path}/a').writeAsString('old');
    await File('${stage.path}/a').writeAsString('new');
    await Directory('${root.path}/b').create();
    await expectLater(
      BackupPublication(
        stageRoot: stage,
        rollbackRoot: rollback,
        replacements: [replacement('a'), replacement('b')],
      ).publish(),
      throwsA(isA<FileSystemException>()),
    );
    expect(await File('${root.path}/a').readAsString(), 'old');
    expect(await File('${stage.path}/a').readAsString(), 'new');
  });

  test('directory replacement drops old-only files and finalize removes old data', () async {
    final old = await Directory('${root.path}/live').create();
    await File('${old.path}/old-only').writeAsString('old');
    final next = await Directory('${stage.path}/next').create();
    await File('${next.path}/new-only').writeAsString('new');
    final commit = await BackupPublication(
      stageRoot: stage,
      rollbackRoot: rollback,
      replacements: [BackupReplacement(
        staged: next,
        destination: old,
        kind: BackupReplacementKind.directory,
      )],
    ).publish();
    await commit.finalizeCommit();
    expect(await File('${old.path}/old-only').exists(), isFalse);
    expect(await File('${old.path}/new-only').readAsString(), 'new');
    expect(await rollback.list().toList(), isEmpty);
  });
}
