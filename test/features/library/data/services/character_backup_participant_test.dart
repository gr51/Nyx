// 验证角色备份只包含已导入且可读的卡片，排除内置角色、删除标记与坏记录。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/data/services/character_backup_participant.dart';

void main() {
  test('records are validated together and deleted or builtin cards stay out', () async {
    final root = await Directory.systemTemp.createTemp('nyx-character-backup-');
    try {
      final docs = await Directory('${root.path}/documents').create();
      final stage = await Directory('${root.path}/stage').create();
      final ids = ['a' * 32, 'b' * 32, 'c' * 32, 'builtin-example'];
      for (final id in ids) {
        final card = File('${docs.path}/characters-v1/$id/card.json');
        await card.parent.create(recursive: true);
        await card.writeAsString(jsonEncode({'name': '合成角色', 'description': '合成描述', 'first_mes': '你好'}));
      }
      await File('${docs.path}/characters-v1/${ids[0]}/library-removal.json').writeAsString('0');
      await File('${docs.path}/characters-v1/${ids[1]}/library-removal.json').writeAsString('1');
      await File('${docs.path}/characters-v1/${ids[2]}/portrait.png').writeAsString('broken');
      final participant = CharacterBackupParticipant(docs);
      final result = await participant.collect(stage);
      expect(result.skippedEntries, 1);
      expect(result.files.map((f) => f.relativePath), ['characters-v1/${ids[0]}/card.json']);
      await participant.validate(stage);
      expect(await File('${stage.path}/characters-v1/${ids[2]}/card.json').exists(), isFalse);
    } finally {
      await root.delete(recursive: true);
    }
  });
}
