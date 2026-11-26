// 验证外观备份兼容旧版全局文档，并拒绝引用缺失或哈希不符的背景资产。
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/appearance/data/services/appearance_backup_participant.dart';
import 'package:nyx/features/appearance/data/services/background_image_mapper.dart';
import 'package:nyx/features/appearance/domain/models/background_image.dart';

import '../../../../support/character_card_fixture.dart';

void main() {
  test('default background and matching PNG round trip and roll back together', () async {
    final root = await Directory.systemTemp.createTemp('nyx-background-backup-');
    try {
      final docs = await Directory('${root.path}/documents').create();
      final support = await Directory('${root.path}/support').create();
      final stage = await Directory('${root.path}/stage').create();
      final png = testPng();
      final id = 'background-${sha256.convert(png)}.png';
      final asset = File('${support.path}/background-images-v1/$id');
      await asset.parent.create();
      await asset.writeAsBytes(png);
      final selection = BackgroundImageMapper.encodeDefault(
        BackgroundImageSelection.image(BackgroundImageRef(id)),
      );
      final defaults = File('${docs.path}/nyx-background-image.json');
      await defaults.writeAsBytes(selection);
      final participant = AppearanceBackupParticipant(docs, support);
      final result = await participant.collect(stage);
      expect(result.files.length, 2);
      expect(result.skippedEntries, 0);
      await participant.validate(stage);
      expect(await File('${stage.path}/background-images-v1/$id').readAsBytes(), png);
      await defaults.writeAsString('previous default');
      final commit = await participant.publish(stage, Directory('${root.path}/rollback'));
      expect(await defaults.readAsBytes(), selection);
      expect(await asset.readAsBytes(), png);
      await commit.rollback();
      expect(await defaults.readAsString(), 'previous default');
      expect(await asset.readAsBytes(), png);
    } finally {
      await root.delete(recursive: true);
    }
  });

  test('legacy appearance bytes are kept and missing default asset is skipped', () async {
    final root = await Directory.systemTemp.createTemp('nyx-appearance-backup-');
    try {
      final docs = await Directory('${root.path}/documents').create();
      final support = await Directory('${root.path}/support').create();
      final stage = await Directory('${root.path}/stage').create();
      final bytes = utf8.encode(jsonEncode({'version': 1, 'mode': 'system',
        'lightPreset': 'parchment', 'darkPreset': 'indigoMist', 'layout': 'novel', 'readingSize': 16.5}));
      await File('${docs.path}/nyx-appearance.json').writeAsBytes(bytes);
      await File('${docs.path}/nyx-background-image.json').writeAsBytes(
        BackgroundImageMapper.encodeDefault(BackgroundImageSelection.image(BackgroundImageRef('background-${'a' * 64}.png'))),
      );
      final participant = AppearanceBackupParticipant(docs, support);
      final result = await participant.collect(stage);
      expect(result.skippedEntries, 1);
      expect(result.files.single.relativePath, 'nyx-appearance.json');
      expect(await File('${stage.path}/nyx-appearance.json').readAsBytes(), bytes);
      await participant.validate(stage);
      final asset = File('${stage.path}/background-images-v1/background-${'b' * 64}.png');
      await asset.parent.create();
      await asset.writeAsString('not a PNG');
      await expectLater(participant.validate(stage), throwsA(isA<Exception>()));
    } finally {
      await root.delete(recursive: true);
    }
  });
}
