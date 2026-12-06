// 验证预设兼容与角色编辑页面的源码边界，防止重引入数据层或文件选择实现。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('preset presentation uses the domain contract for every format operation', () {
    for (final path in [
      'lib/features/chat_resources/presentation/view_models/preset_compatibility_view_model.dart',
      'lib/features/chat_resources/presentation/pages/preset_editor_page.dart',
      'lib/features/chat_resources/presentation/widgets/preset_compatibility_notice.dart',
      'lib/features/chat_resources/presentation/widgets/preset_compatibility_scope.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(
        source,
        isNot(
          matches(r'''import\s+['"][^'"]*(?:/data/|dart:convert|dart:io)'''),
        ),
        reason: path,
      );
      expect(source, isNot(contains('selectStPresetCharacter')), reason: path);
      expect(source, isNot(contains('diagnoseStPreset')), reason: path);
      expect(source, isNot(contains('StPresetExporter.encode')), reason: path);
      expect(source, isNot(contains('preparePresetEditorDraft')), reason: path);
    }
    final domain = File(
      'lib/features/chat_resources/domain/services/preset_compatibility.dart',
    ).readAsStringSync();
    expect(
      domain,
      isNot(
        matches(
          r'''import\s+['"][^'"]*(?:/data/|dart:convert|dart:io|flutter)''',
        ),
      ),
    );
    expect(domain, isNot(contains('jsonDecode')));
    expect(domain, isNot(contains('utf8')));
    expect(domain, contains('abstract interface class PresetCompatibility'));
    final implementation = File(
      'lib/features/chat_resources/data/services/st_preset_compatibility.dart',
    ).readAsStringSync();
    expect(implementation, contains('implements PresetCompatibility'));
    expect(implementation, contains('StPresetExporter.encode'));
  });

  test(
    'character editor receives the picker through production composition',
    () {
      for (final path in [
        'lib/features/library/presentation/pages/character_editor_page.dart',
        'lib/features/library/presentation/pages/library_page.dart',
      ]) {
        final source = File(path).readAsStringSync();
        expect(
          source,
          isNot(matches(r'''import\s+['"][^'"]*/data/''')),
          reason: path,
        );
        expect(source, isNot(contains('CharacterImportFiles')), reason: path);
        expect(
          source,
          contains('pickExpression: widget.pickExpression'),
          reason: path,
        );
      }
      expect(
        File('lib/app/app.dart').readAsStringSync(),
        contains(
          'pickCharacterExpression: widget.characterImportFiles.pickExpression',
        ),
      );
      expect(
        File('lib/app/routes.dart').readAsStringSync(),
        contains(
          'pickCharacterExpression ?? const CharacterImportFiles().pickExpression',
        ),
      );
    },
  );
}
