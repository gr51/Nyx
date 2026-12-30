// 将智能导入的解析和目录预检放到后台 isolate，头像沿用共享解码校验。
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart' show PlatformException;
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/library/data/services/character_portrait_validator.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/smart_import/data/services/import_coordinator.dart';
import 'package:nyx/features/smart_import/data/services/plugin_import_payload_decoder.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';

import '../../domain/models/smart_import_detection.dart';
import '../../domain/models/smart_import_preview.dart';
import 'smart_import_parser.dart';
import 'smart_import_resource_preparer.dart';

final class SmartImportFiles {
  const SmartImportFiles({this.importers});

  /// 默认使用全局导入器目录；Nyx 原生显式标识优先走原生，其余先按优先级询问插件。
  final NyxImporterRegistry? importers;

  Future<SmartImportPreview> inspect(LocalFile file) async {
    Future<SmartImportPreview> finishPreview(SmartImportPreview preview) async {
      final draft = preview.characterDraft;
      if (draft == null) return preview;
      final prepared = await prepareCharacterImportPortrait(draft);
      return identical(prepared, draft)
          ? preview
          : preview.withCharacterDraft(prepared);
    }

    return ImportCoordinator(importers: importers).dispatch(
      fileName: file.name,
      bytes: file.bytes,
      parseNative: () async => finishPreview(await compute(_parseNative, file)),
      accepts: (result) =>
          result.character != null ||
          result.catalog != null ||
          result.chat != null ||
          result.notice != null,
      onPluginHandled: (resolved) async {
        final result = resolved.result;
        final resources = decodePluginCatalogPayload(result.catalog);
        final character = await decodePluginCharacterPayload(result.character);
        if (result.notice case final notice?
            when character == null && resources.isEmpty && result.chat == null) {
          return SmartImportPreview(
            kind: SmartImportKind.notice,
            fileName: file.name,
            noticeLabel: notice.label,
            noticeMessage: notice.message,
            requiresCompatibilityMode: notice.requiresCompatibilityMode,
            importerIsCurrent: resolved.isCurrent,
          );
        }
        if (result.chat != null && character == null && resources.isEmpty) {
          return SmartImportPreview(
            kind: SmartImportKind.chatHistory,
            fileName: file.name,
            importerIsCurrent: resolved.isCurrent,
          );
        }
        if (character == null && resources.isEmpty) {
          throw const SmartImportException(SmartImportIssue.unsupported);
        }
        final preview = pluginImportPreview(
          file.name,
          resources,
          character: character?.withImportLease(resolved.isCurrent),
          importerIsCurrent: resolved.isCurrent,
        );
        return finishPreview(preview);
      },
      onPluginRejected: (_) => throw const SmartImportException(
        SmartImportIssue.unreadable,
      ),
      onUnhandledFallback: (importerFailure) async {
        try {
          return await finishPreview(await compute(_parse, file));
        } on SmartImportException catch (error) {
          if (error.issue == SmartImportIssue.unreadable ||
              error.issue == SmartImportIssue.tooLarge) {
            rethrow;
          }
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
      },
    );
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

SmartImportPreview _parseNative(LocalFile file) =>
    parseSmartImport(file.bytes, fileName: file.name, nativeOnly: true);

SmartImportPreview _parse(LocalFile file) =>
    parseSmartImport(file.bytes, fileName: file.name, nativeOnly: false);

List<CatalogResource> _prepare(
  (List<CatalogResource>, ResourceCatalogSnapshot?, ResourceCatalogSnapshot)
  input,
) => prepareSmartImportResourceDrafts(input.$1, input.$2, input.$3);
