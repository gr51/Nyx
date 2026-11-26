// 验证公共参与者按记录跳过坏数据、计数、限制输入及整分区替换。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';

final class _Participant extends FileBackupParticipant {
  _Participant(this.root);
  final Directory root;
  @override
  BackupSection get section => BackupSection.personas;
  @override
  int get maxFileBytes => 16;
  @override
  List<BackupStorageArea> get areas => [BackupStorageArea(
    archivePath: 'records', target: root, isDirectory: true,
  )];
  @override
  bool accepts(String path) => path.startsWith('records/') && path.endsWith('.json');
  @override
  Future<void> validateRecord(Map<String, File> files) async {
    if (await files.values.single.readAsString() != 'valid') {
      throw const FormatException('Invalid synthetic record');
    }
  }
}

void main() {
  late Directory root;
  late Directory live;
  late Directory stage;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-participant-');
    live = await Directory('${root.path}/live').create();
    stage = await Directory('${root.path}/stage').create();
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('bad and oversized records are skipped and counted without copying temp files', () async {
    await File('${live.path}/good.json').writeAsString('valid');
    await File('${live.path}/bad.json').writeAsString('broken');
    await File('${live.path}/big.json').writeAsString('x' * 17);
    await File('${live.path}/cache.tmp').writeAsString('temporary');
    final participant = _Participant(live);
    final collection = await participant.collect(stage);
    expect(collection.skippedEntries, 2);
    expect(collection.files.single.relativePath, 'records/good.json');
    await participant.validate(stage);
    expect(await File('${stage.path}/records/bad.json').exists(), isFalse);
    expect((await participant.measure()).entryCount, 3);
  });

  test('unknown staged file is rejected before publishing', () async {
    final records = await Directory('${stage.path}/records').create();
    await File('${records.path}/unknown.tmp').writeAsString('valid');
    await File('${live.path}/existing.json').writeAsString('valid');
    await expectLater(
      _Participant(live).publish(stage, Directory('${root.path}/rollback')),
      throwsA(isA<BackupFailure>().having((e) => e.kind, 'kind', BackupFailureKind.corrupted)),
    );
    expect(await File('${live.path}/existing.json').exists(), isTrue);
  });

  test('a damaged live storage area is skipped rather than aborting export', () async {
    final damaged = await File('${root.path}/damaged').writeAsString('not a directory');
    final participant = _Participant(Directory(damaged.path));
    final collection = await participant.collect(stage);
    expect(collection.files, isEmpty);
    expect(collection.skippedEntries, 1);
    expect((await participant.measure()).byteCount, 0);
  });

  test('JSON snapshot reader rejects duplicate keys before feature decoding', () async {
    final file = await File('${stage.path}/duplicate.json').writeAsString('{"a":1,"a":2}');
    await expectLater(readBackupJsonFile(file, 32), throwsFormatException);
    await file.writeAsString('{"a":1}');
    expect(await readBackupJsonFile(file, 32), await file.readAsBytes());
  });
}
