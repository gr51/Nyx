// 静态约束领域无平台依赖、共享资源无会话反向依赖，并保持生产目录接口隔离。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final root = Directory('lib');
  final imports = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''', multiLine: true);
  Iterable<String> dependencies(File file) => imports
      .allMatches(file.readAsStringSync())
      .map((match) => match.group(1)!);

  test('domain source does not depend on Flutter, IO, data or presentation', () {
    for (final file in root.listSync(recursive: true).whereType<File>()) {
      final path = file.path.replaceAll('\\', '/');
      if (!path.endsWith('.dart') || !path.contains('/domain/')) continue;
      for (final uri in dependencies(file)) {
        expect(uri == 'dart:io' || uri == 'dart:ui' ||
            uri.startsWith('package:flutter/') || uri.startsWith('package:material_ui/') ||
            uri.contains('/data/') || uri.contains('/presentation/'), isFalse,
            reason: '$path imports $uri');
      }
    }
  });

  test('core source does not depend on feature implementations', () {
    for (final file in Directory(
      'lib/core',
    ).listSync(recursive: true).whereType<File>()) {
      final path = file.path.replaceAll('\\', '/');
      if (!path.endsWith('.dart')) continue;
      for (final uri in dependencies(file)) {
        final normalizedUri = uri.replaceAll('\\', '/');
        expect(
          normalizedUri.startsWith('package:nyx/features/') ||
              normalizedUri.startsWith('../features/') ||
              normalizedUri.startsWith('../../features/'),
          isFalse,
          reason: '$path imports $uri',
        );
      }
    }
  });

  test('resources and appearance do not depend on chat implementation', () {
    for (final feature in ['chat_resources', 'appearance']) {
      for (final file in Directory('lib/features/$feature').listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        for (final uri in dependencies(file)) {
          expect(uri.contains('stories/'), isFalse, reason: '${file.path} imports $uri');
        }
      }
    }
  });

  test('library presentation uses the read-only catalog contract', () {
    for (final file in Directory('lib/features/library/presentation').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      expect(file.readAsStringSync(), isNot(contains('test_character_catalog.dart')), reason: file.path);
    }
    expect(File('lib/features/stories/domain/services/chat_resource_compiler.dart').existsSync(), isTrue);
    expect(File('lib/features/stories/domain/services/chat_turn_planner.dart').existsSync(), isTrue);
    expect(File('lib/features/chat_resources/domain/services/chat_resource_compiler.dart').existsSync(), isFalse);
    expect(File('lib/features/chat_resources/domain/services/chat_turn_planner.dart').existsSync(), isFalse);
  });
}
