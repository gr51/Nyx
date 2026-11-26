// 验证插件备份核对安装收据与每个文件哈希，篡改的包整条跳过。
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import 'package:nyx/features/plugins/data/services/plugin_archive_validator.dart';
import 'package:nyx/features/plugins/data/services/plugin_backup_participant.dart';
import 'package:nyx/features/plugins/data/services/plugin_installation_receipt.dart';
import 'package:nyx/features/plugins/data/services/plugin_session_state_codec.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';

import '../../plugin_package_fixture.dart';

void main() {
  test('session state preserves bytes and rejects identity and value limits', () async {
    final root = await Directory.systemTemp.createTemp('nyx-plugin-state-backup-');
    try {
      final docs = await Directory('${root.path}/documents').create();
      final support = await Directory('${root.path}/support').create();
      final stage = await Directory('${root.path}/stage').create();
      final scope = PluginStateScope(
        sessionId: 'session-fixture',
        pluginId: 'fixture',
        digest: 'a' * 64,
      );
      final hash = sha256.convert(utf8.encode(
        '${scope.sessionId}\n${scope.pluginId}\n${scope.digest}',
      ));
      final path = 'plugin-session-state-v1/$hash.json';
      final bytes = PluginSessionStateCodec.encode({'turn': '合成状态'}, scope);
      final live = File('${docs.path}/$path');
      await live.parent.create();
      await live.writeAsBytes(bytes);
      final participant = PluginBackupParticipant(docs, support);
      final result = await participant.collect(stage);
      expect(result.files.single.relativePath, path);
      expect(result.skippedEntries, 0);
      final staged = File('${stage.path}/$path');
      expect(await staged.readAsBytes(), bytes);
      await participant.validate(stage);

      final document = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      document['values'] = {'turn': 'x' * 8193};
      await staged.writeAsString(jsonEncode(document));
      await expectLater(participant.validate(stage), throwsA(
        isA<BackupFailure>().having((e) => e.kind, 'kind', BackupFailureKind.limitExceeded),
      ));
      document['values'] = {'turn': 'ok'};
      document['sessionId'] = 'session-other';
      await staged.writeAsString(jsonEncode(document));
      await expectLater(participant.validate(stage), throwsFormatException);
    } finally {
      await root.delete(recursive: true);
    }
  });

  test('installed package round trips without execution and corrupted package is skipped', () async {
    final root = await Directory.systemTemp.createTemp('nyx-plugin-backup-');
    try {
      final docs = await Directory('${root.path}/documents').create();
      final support = await Directory('${root.path}/support').create();
      final package = const PluginArchiveValidator().validate(pluginZip());
      final version = await Directory('${support.path}/plugins-v1/${package.manifest.id}/${package.digest}').create(recursive: true);
      for (final entry in package.files.entries) {
        final file = File('${version.path}/${entry.key}');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(entry.value);
      }
      final installation = PluginInstallation(manifest: package.manifest, digest: package.digest,
        installedAt: DateTime.utc(2026), grantedCapabilities: package.manifest.capabilities);
      await File('${version.path}/.installation.json').writeAsBytes(PluginInstallationReceiptCodec.encode(installation, package));
      final participant = PluginBackupParticipant(docs, support);
      final stage = await Directory('${root.path}/stage').create();
      final result = await participant.collect(stage);
      expect(result.files.length, package.files.length + 1);
      expect(result.skippedEntries, 0);
      await participant.validate(stage);
      await File('${version.path}/${package.manifest.entry}').writeAsString('tampered');
      final bad = await participant.collect(await Directory('${root.path}/bad').create());
      expect(bad.files, isEmpty);
      expect(bad.skippedEntries, 1);
    } finally {
      await root.delete(recursive: true);
    }
  });
}
