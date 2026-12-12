// 将智能导入的解析和目录预检放到后台 isolate，头像沿用共享解码校验。
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart' show PlatformException;
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/library/data/services/character_portrait_validator.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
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
    SmartImportPreview preview;
    try {
      preview = await compute(_parse, file);
    } on SmartImportException catch (error) {
      if (error.issue == SmartImportIssue.unreadable ||
          error.issue == SmartImportIssue.tooLarge) {
        rethrow;
      }
      Object? importerFailure;
      final resolved = await (importers ?? NyxImporterRegistry.instance)
          .resolveWithLease(
            file.name,
            file.bytes,
            accepts: (result) =>
                result.character != null ||
                result.resources.isNotEmpty ||
                result.chat != null,
            onError: (failure) => importerFailure ??= failure,
          );
      if (resolved == null) {
        if (importerFailure case final CharacterImportException failure) {
          throw failure;
        }
        if (importerFailure case final PlatformException failure) {
          if (failure.code == 'response_too_large' ||
              failure.code == 'pending_limit') {
            throw const SmartImportException(SmartImportIssue.tooLarge);
          }
          if (failure.code == 'callback_timeout') {
            throw const SmartImportException(SmartImportIssue.unreadable);
          }
        }
        rethrow;
      }
      final result = resolved.result;
      if (result.chat != null &&
          result.character == null &&
          result.resources.isEmpty) {
        return SmartImportPreview(
          kind: SmartImportKind.chatHistory,
          fileName: file.name,
          importerIsCurrent: resolved.isCurrent,
        );
      }
      preview = pluginImportPreview(
        file.name,
        result.resources,
        character: result.character,
        importerIsCurrent: resolved.isCurrent,
      );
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
  ) async {
    final drafts = await compute(
      _prepare,
      (preview.resources, preview.bundle, current),
    );
    return preview.withResources(drafts, current.revision);
  }
}

SmartImportPreview _parse(LocalFile file) =>
    parseSmartImport(file.bytes, fileName: file.name, nativeOnly: false);

List<CatalogResource> _prepare(
  (List<CatalogResource>, ResourceCatalogSnapshot?, ResourceCatalogSnapshot)
  input,
) => prepareSmartImportResourceDrafts(input.$1, input.$2, input.$3);
