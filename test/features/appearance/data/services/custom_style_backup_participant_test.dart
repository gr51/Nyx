// 验证受限气泡 CSS 的逐字备份、空样式语义、分区删除及错误输入拒绝。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/appearance/data/services/custom_style_backup_participant.dart';

void main() {
  late Directory root;
  late Directory support;
  late Directory stage;
  late CustomStyleBackupParticipant participant;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nyx-custom-css-backup-');
    support = await Directory('${root.path}/support').create();
    stage = await Directory('${root.path}/stage').create();
    participant = CustomStyleBackupParticipant(support);
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('saved CSS bytes roundtrip and rollback leaves neighboring assets intact', () async {
    const source = ' .msg-bubble { color: #123; border-radius: 0px; }\n';
    final css = await File('${support.path}/${CustomStyleBackupParticipant.fileName}')
        .writeAsBytes(ascii.encode(source));
    final background = await File('${support.path}/keep-background.png').writeAsString('keep');
    final collection = await participant.collect(stage);
    expect(collection.skippedEntries, 0);
    expect(collection.files.single.relativePath, CustomStyleBackupParticipant.fileName);
    await participant.validate(stage);
    await css.writeAsString('.msg-bubble { color: #fff; }');
    final commit = await participant.publish(stage, Directory('${root.path}/rollback'));
    expect(await css.readAsString(), source);
    expect(await background.readAsString(), 'keep');
    await commit.rollback();
    expect(await css.readAsString(), '.msg-bubble { color: #fff; }');
    expect(await background.readAsString(), 'keep');
  });

  test('zero-byte saved style is an entry while empty partition removes the file', () async {
    final css = await File('${support.path}/${CustomStyleBackupParticipant.fileName}')
        .writeAsString('');
    final collection = await participant.collect(stage);
    expect(collection.files.single.byteCount, 0);
    await participant.validate(stage);
    await css.writeAsString('.msg-bubble { color: #fff; }');
    final commit = await participant.publish(stage, Directory('${root.path}/rollback-style'));
    expect(await css.exists(), isTrue);
    expect(await css.length(), 0);
    await commit.finalizeCommit();
    final empty = await Directory('${root.path}/empty').create();
    final removed = await participant.publish(empty, Directory('${root.path}/rollback-empty'));
    expect(await css.exists(), isFalse);
    await removed.rollback();
    expect(await css.exists(), isTrue);
    expect(await css.length(), 0);
  });

  test('unsupported and non-ASCII CSS is skipped or rejected before publication', () async {
    for (final (index, source) in [
      '.msg-bubble { background-image: url(https://invalid.example/image); }',
      '.msg-bubble { color: #fff; } /* 非 ASCII */',
    ].indexed) {
      final css = await File('${support.path}/${CustomStyleBackupParticipant.fileName}')
          .writeAsString(source);
      final collection = await participant.collect(stage);
      expect(collection.files, isEmpty);
      expect(collection.skippedEntries, 1);
      await File('${stage.path}/${CustomStyleBackupParticipant.fileName}').writeAsString(source);
      await expectLater(
        participant.publish(stage, Directory('${root.path}/rollback-$index')),
        throwsA(isA<FormatException>()),
      );
      expect(await css.readAsString(), source);
      await File('${stage.path}/${CustomStyleBackupParticipant.fileName}').delete();
    }
  });
}
