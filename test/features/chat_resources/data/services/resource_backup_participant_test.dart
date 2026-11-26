// 验证资源备份复用目录映射器，保持原字节并拒绝恢复未知字段。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/data/services/resource_backup_participant.dart';
import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_script_source.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';

void main() {
  test('v8 regex source metadata survives the backup participant round trip', () async {
    final root = await Directory.systemTemp.createTemp('nyx-resource-v8-backup-');
    try {
      final docs = await Directory('${root.path}/documents').create();
      final stage = await Directory('${root.path}/stage').create();
      const source = RegexScriptSource(
        document: '{"scriptName":"synthetic","findRegex":"/a/g",'
            '"replaceString":"b","placement":[3,1,77,6],'
            '"scriptType":"PRESET","future":{"nested":[null,4,"v"]}}',
        fallbackName: 'synthetic-source',
      );
      final snapshot = ResourceCatalogSnapshot(
        revision: 1,
        regexRules: [
          RegexRule(
            id: 'regex-v8',
            name: 'Synthetic regex',
            revision: 1,
            pattern: '/a/g',
            replacement: 'b',
            scriptPlacements: const [
              RegexScriptPlacement.slashCommand,
              RegexScriptPlacement.userInput,
              RegexScriptPlacement.reasoning,
            ],
            scriptType: RegexScriptType.preset,
            scriptSource: source,
          ),
        ],
      );
      final bytes = ResourceCatalogMapper.encode(snapshot);
      expect(ResourceCatalogMapper.version, 11);
      final live = File('${docs.path}/${ResourceBackupParticipant.fileName}');
      await live.writeAsBytes(bytes);
      final participant = ResourceBackupParticipant(docs);
      await participant.collect(stage);
      await participant.validate(stage);
      final restored = ResourceCatalogMapper.decode(
        await File('${stage.path}/${ResourceBackupParticipant.fileName}').readAsBytes(),
      );
      expect(restored.regexRules.single.scriptSource, source);
      final commit = await participant.publish(stage, Directory('${root.path}/rollback'));
      expect(
        ResourceCatalogMapper.decode(await live.readAsBytes()).regexRules.single.scriptSource,
        source,
      );
      await commit.rollback();
      expect(ResourceCatalogMapper.decode(await live.readAsBytes()).regexRules.single.scriptSource, source);
    } finally {
      await root.delete(recursive: true);
    }
  });

  test('valid catalog round trips and malformed replacement leaves live data intact', () async {
    final root = await Directory.systemTemp.createTemp('nyx-resource-backup-');
    try {
      final docs = await Directory('${root.path}/documents').create();
      final stage = await Directory('${root.path}/stage').create();
      final bytes = ResourceCatalogMapper.encode(ResourceCatalogSnapshot());
      final live = File('${docs.path}/${ResourceBackupParticipant.fileName}');
      await live.writeAsBytes(bytes);
      final participant = ResourceBackupParticipant(docs);
      final result = await participant.collect(stage);
      expect(result.files.single.byteCount, bytes.length);
      await participant.validate(stage);
      await File('${stage.path}/${ResourceBackupParticipant.fileName}').writeAsString('{}');
      await expectLater(participant.publish(stage, Directory('${root.path}/rollback')), throwsA(isA<ResourceCatalogException>()));
      expect(await live.readAsBytes(), bytes);
    } finally {
      await root.delete(recursive: true);
    }
  });
}
