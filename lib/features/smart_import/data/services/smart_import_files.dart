// 将智能导入的解析和目录预检放到后台 isolate，头像沿用共享解码校验。
import 'package:flutter/foundation.dart' show compute;
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/library/data/services/character_portrait_validator.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';

import '../../domain/models/smart_import_detection.dart';
import '../../domain/models/smart_import_preview.dart';
import 'smart_import_parser.dart';
import 'smart_import_resource_preparer.dart';

final class SmartImportFiles {
  const SmartImportFiles({this.importers});

  /// 默认使用全局导入器目录；内置解析器无法识别时按优先级询问。
  final NyxImporterRegistry? importers;

  Future<SmartImportPreview> inspect(LocalFile file) async {
    final SmartImportPreview preview;
    try {
      preview = await compute(_parse, file);
    } on SmartImportException catch (error) {
      if (error.issue == SmartImportIssue.unreadable ||
          error.issue == SmartImportIssue.tooLarge) {
        rethrow;
      }
      final resolved = await (importers ?? NyxImporterRegistry.instance)
          .resolve(file.name, file.bytes);
      if (resolved == null) rethrow;
      return pluginImportPreview(file.name, resolved.$2.resources);
    }
    final draft = preview.characterDraft;
    if (draft == null) return preview;
    final prepared = await prepareCharacterImportPortrait(draft);
    return identical(prepared, draft)
        ? preview
        : preview.withCharacterDraft(prepared);
  }

  Future<SmartImportPreview> prepareResources(
    SmartImportPreview preview,
    ResourceCatalogSnapshot current,
  ) => compute(_prepare, (preview, current));
}

SmartImportPreview _parse(LocalFile file) =>
    parseSmartImport(file.bytes, fileName: file.name);

SmartImportPreview _prepare((SmartImportPreview, ResourceCatalogSnapshot) input) =>
    prepareSmartImportResources(input.$1, input.$2);
