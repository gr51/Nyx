// 验证全局变量日志原样备份、独立替换回滚，以及摘要和回放链校验。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/global_variable_backup_participant.dart';
import 'package:nyx/features/stories/data/services/global_variable_document.dart';
import 'package:nyx/features/stories/data/services/global_variable_mapper.dart';
import 'package:nyx/features/stories/data/services/variable_file_store.dart';
import 'package:nyx/features/stories/domain/variables/variable_address.dart';
import 'package:nyx/features/stories/domain/variables/variable_values.dart';
import 'package:nyx/features/stories/domain/variables/variable_write_port.dart';

void main() {
  late Directory root;
  late Directory documents;
  late Directory stage;
  late GlobalVariableBackupParticipant participant;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-global-backup-');
    documents = await Directory('${root.path}/documents').create();
    stage = await Directory('${root.path}/stage').create();
    participant = GlobalVariableBackupParticipant(documents);
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('checkpoint, journal and receipts preserve their bytes and revision', () async {
    final document = GlobalVariableDocument.empty().append(VariableWriteOperation(
      opId: 'vm2-0-${'a' * 32}',
      address: VariableAddress.global(),
      values: VariableValues({'name': '旅人', 'count': 0, 'enabled': false}),
    ));
    final bytes = GlobalVariableMapper.encode(document);
    final file = await File('${documents.path}/${VariableFileStore.fileName}')
        .writeAsBytes(bytes);
    final unrelated = await File('${documents.path}/keep-session.json').writeAsString('keep');
    final collection = await participant.collect(stage);
    expect(collection.skippedEntries, 0);
    expect(collection.files.single.relativePath, VariableFileStore.fileName);
    expect(await File('${stage.path}/${VariableFileStore.fileName}').readAsBytes(), bytes);
    await participant.validate(stage);
    await file.writeAsString('previous variables');

    final commit = await participant.publish(stage, Directory('${root.path}/rollback'));
    expect(await file.readAsBytes(), bytes);
    final restored = GlobalVariableMapper.decode(await file.readAsBytes());
    expect(restored.revision, 1);
    expect(restored.values.entries['count'], 0);
    expect(restored.values.entries['enabled'], isFalse);
    expect(restored.receipts.single.opId, document.receipts.single.opId);
    expect(await unrelated.readAsString(), 'keep');
    await commit.rollback();
    expect(await file.readAsString(), 'previous variables');
    expect(await unrelated.readAsString(), 'keep');
  });

  test('empty partition clears only the global variable document', () async {
    final file = await File('${documents.path}/${VariableFileStore.fileName}')
        .writeAsBytes(GlobalVariableMapper.encode(GlobalVariableDocument.empty()));
    final before = await file.readAsBytes();
    final session = await File('${documents.path}/keep-session.json').writeAsString('keep');
    final commit = await participant.publish(stage, Directory('${root.path}/rollback'));
    expect(await file.exists(), isFalse);
    expect(await session.readAsString(), 'keep');
    await commit.rollback();
    expect(await file.readAsBytes(), before);
  });

  test('corrupt checksum is skipped during export and rejected on restore', () async {
    final raw = jsonDecode(utf8.decode(
      GlobalVariableMapper.encode(GlobalVariableDocument.empty()),
    )) as Map<String, dynamic>;
    raw['checksum'] = '0' * 64;
    final invalid = utf8.encode(jsonEncode(raw));
    final file = await File('${documents.path}/${VariableFileStore.fileName}')
        .writeAsBytes(invalid);
    final collection = await participant.collect(stage);
    expect(collection.files, isEmpty);
    expect(collection.skippedEntries, 1);
    await File('${stage.path}/${VariableFileStore.fileName}').writeAsBytes(invalid);
    await expectLater(
      participant.publish(stage, Directory('${root.path}/rollback')),
      throwsA(isA<FormatException>()),
    );
    expect(await file.readAsBytes(), invalid);
  });
}
