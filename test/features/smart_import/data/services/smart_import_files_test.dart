// 检查后台解析桥接及共享头像解码校验，文件服务本身不写仓库。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_files.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_detection.dart';

import '../../../../support/character_card_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PNG 后台解析后通过共享头像校验返回角色草稿', () async {
    const files = SmartImportFiles();
    final preview = await files.inspect((name: '角色.png', bytes: cardPng()));
    expect(preview.kind, SmartImportKind.character);
    expect(preview.characterDraft?.portraitBytes, isNotNull);
    expect(preview.characterDraft?.card.name, '测试角色');
  });

  test('资源在后台读取和预检后带目录修订，当前目录不变', () async {
    const files = SmartImportFiles();
    final preview = await files.inspect((name: '预设.json', bytes: jsonBytes({'prompts': []})));
    final catalog = ResourceCatalogSnapshot(revision: 2);
    final ready = await files.prepareResources(preview, catalog);
    expect(ready.expectedRevision, 2);
    expect(ready.resources.single.kind, ResourceKind.preset);
    expect(catalog.presets, isEmpty);
  });
}
