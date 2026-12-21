// 解码插件导入器返回的角色与资源目录纯载荷，使插件内核不反向依赖业务编解码器。
import 'dart:isolate';

import 'package:nyx/features/chat_resources/data/services/resource_catalog_mapper.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/library/data/services/nyx_character_import.dart';
import 'package:nyx/features/library/data/services/plugin_character_import.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';

Future<CharacterImportDraft?> decodePluginCharacterPayload(
  NyxCharacterImportPayload? payload,
) async {
  if (payload == null) return null;
  if (payload.projection case final projectionFields?) {
    final inputBytes = payload.inputBytes!;
    return Isolate.run(
      () => decodePluginCharacterImport(
        projectionFields,
        inputBytes: inputBytes,
      ),
      debugName: 'plugin-character-projection',
    );
  }
  final documentBytes = payload.documentBytes!;
  return Isolate.run(
    () => decodeNyxCharacterImport(documentBytes),
    debugName: 'plugin-character-import',
  );
}

List<CatalogResource> decodePluginCatalogPayload(
  NyxCatalogImportPayload? payload,
) {
  if (payload == null) return const [];
  final snapshot = ResourceCatalogMapper.decode(payload.bytes);
  return [
    for (final kind in ResourceKind.values) ...snapshot.resources(kind),
  ];
}
