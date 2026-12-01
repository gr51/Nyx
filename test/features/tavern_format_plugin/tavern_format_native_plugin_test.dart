// 验证酒馆格式插件的清单、依赖声明、资源导入器与 ST 聊天导出。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/services/builtin_native_plugin_catalog.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/stories/data/services/st_chat_jsonl_codec.dart';
import 'package:nyx/features/tavern_format_plugin/data/services/tavern_chat_exporter.dart';
import 'package:nyx/features/tavern_format_plugin/data/services/tavern_resource_importer.dart';
import 'package:nyx/features/tavern_format_plugin/domain/tavern_format_plugin_ids.dart';
import 'package:nyx/features/tavern_format_plugin/tavern_format_native_plugin.dart';

void main() {
  test('清单合法并登记到内置目录', () {
    final manifest = TavernFormatNativePlugin.manifest();
    expect(manifest.validate, returnsNormally);
    expect(manifest.id, TavernFormatPluginIds.manifestId);
    expect(BuiltinNativePluginCatalog().byId(manifest.id), isNotNull);
  });

  test('依赖链声明 MVU → 酒馆助手 → 酒馆格式', () {
    final helper = TavernFormatPluginIds.tavernHelperDependencies();
    final mvu = TavernFormatPluginIds.mvuDependencies();
    expect(helper.validate, returnsNormally);
    expect(mvu.validate, returnsNormally);
    expect(helper.dependencies.keys, [TavernFormatPluginIds.manifestId]);
    expect(mvu.dependencies.keys, [TavernFormatPluginIds.tavernHelperManifestId]);
    for (final id in [
      TavernFormatPluginIds.tavernHelperManifestId,
      TavernFormatPluginIds.mvuManifestId,
    ]) {
      expect(PluginManifestV2.isValidPluginId(id), isTrue);
    }
  });

  test('导入器只接管酒馆资源，其余返回 null', () {
    const importer = TavernResourceImporter();
    expect(importer.tryImport('a.json', utf8.encode('not json')), isNull);
    expect(importer.tryImport('a.json', const []), isNull);
    final regex = importer.tryImport(
      'r.json',
      utf8.encode(
        jsonEncode({
          'scriptName': '去括号',
          'findRegex': r'/\(.*?\)/g',
          'replaceString': '',
        }),
      ),
    );
    expect(regex?.resources, isNotEmpty);
  });

  test('导出 ST JSONL：头部、角色、候选与隐藏楼层', () async {
    final exporter = TavernChatExporter(
      () async => const [
        NyxPluginMessage(id: '1', role: 'user', text: '你好'),
        NyxPluginMessage(
          id: '2',
          role: 'assistant',
          text: 'B',
          swipeIndex: 1,
          swipes: ['A', 'B'],
        ),
        NyxPluginMessage(id: '3', role: 'system', text: '旁白', hidden: true),
      ],
      userName: '旅人',
      characterName: '莉莉',
    );
    final bytes = await exporter.export();
    final lines = const LineSplitter().convert(utf8.decode(bytes));
    expect(lines, hasLength(4));
    final doc = StChatJsonlCodec.decode(bytes);
    expect(doc.header.fields['character_name'], '莉莉');
    expect(doc.messages.map((m) => m.text), ['你好', 'B', '旁白']);
    expect(doc.messages[0].isUser, isTrue);
    expect(doc.messages[0].name, '旅人');
    expect(doc.messages[1].swipes, ['A', 'B']);
    expect(doc.messages[1].selectedSwipeIndex, 1);
    expect(doc.messages[2].isSystem, isTrue);
  });
}
