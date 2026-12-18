// 选择本机的资源 JSON 文件，按资源种类转换为待保存的草稿，一个文件可带来多个。
import 'package:flutter/foundation.dart' show compute;
import 'package:nyx/core/import/json_format_probe.dart';
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/chat_resources/data/services/quick_phrase_codec.dart';
import 'package:nyx/features/chat_resources/data/services/resource_bundle_mapper.dart';
import 'package:nyx/features/chat_resources/data/services/resource_import_preparer.dart';
import 'package:nyx/features/chat_resources/domain/models/quick_phrase_exchange.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/smart_import/data/services/import_coordinator.dart';
import 'package:nyx/features/smart_import/data/services/plugin_import_payload_decoder.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';

final class ResourceImportFiles {
  const ResourceImportFiles({this._pick = pickLocalFile, this._importers});

  static const int? maxFileBytes = null;

  final PickLocalFile _pick;
  final NyxImporterRegistry? _importers;

  /// Lets the user choose a file to become resources of [kind]. Empty when
  /// nothing was chosen. Throws [ResourceImportException] whenever the file
  /// cannot become any.
  Future<List<CatalogResource>> pick(ResourceKind kind) async {
    final preview = await pickWithLease(kind);
    if (preview.isCurrent?.call() == false) {
      throw const ResourceImportException(ResourceImportIssue.unrecognized);
    }
    return preview.drafts;
  }

  /// Carries the parser registration through to the publication check.
  Future<ResourceImportPreview> pickWithLease(ResourceKind kind) async {
    final LocalFile? file;
    try {
      file = await _pick(extensions: const ['json'], maxBytes: maxFileBytes);
    } on LocalDocumentTooLarge {
      throw const ResourceImportException(ResourceImportIssue.tooLarge);
    } on Exception {
      throw const ResourceImportException(ResourceImportIssue.unreadable);
    }
    if (file == null) return const ResourceImportPreview([]);
    return inspect(file, kind);
  }

  Future<ResourceImportPreview> inspect(
    LocalFile file,
    ResourceKind kind,
  ) async {
    Future<ResourceImportPreview> parseNative() async {
      final native = await compute(_readNativeResources, (file, kind));
      if (native == null) {
        throw const ResourceImportException(ResourceImportIssue.unrecognized);
      }
      return ResourceImportPreview(native);
    }

    return ImportCoordinator(importers: _importers).dispatch(
      fileName: file.name,
      bytes: file.bytes,
      parseNative: parseNative,
      accepts: (result) {
        if (result.catalog == null) return false;
        try {
          return decodePluginCatalogPayload(
            result.catalog,
          ).any((item) => item.kind == kind);
        } catch (_) {
          return false;
        }
      },
      acceptsRejection: (_, _, rejectedKind) =>
          rejectedKind == null || rejectedKind == 'resource',
      onPluginHandled: (resolved) async {
        final decoded = decodePluginCatalogPayload(resolved.result.catalog);
        final drafts = await compute(
          _prepareResourceDrafts,
          decoded.where((item) => item.kind == kind).toList(),
        );
        if (!resolved.isCurrent()) {
          throw const ResourceImportException(ResourceImportIssue.unrecognized);
        }
        return ResourceImportPreview(drafts, isCurrent: resolved.isCurrent);
      },
      onPluginRejected: (_) =>
          throw const ResourceImportException(ResourceImportIssue.unrecognized),
      onUnhandledFallback: (_) => parseNative(),
    );
  }
}

List<CatalogResource>? _readNativeResources((LocalFile, ResourceKind) input) {
  final (file, kind) = input;
  final resources = switch (probeJsonFormat(file.bytes).format) {
    ResourceBundleMapper.format => ResourceBundleMapper.decode(
      file.bytes,
    ).resources(kind),
    QuickPhraseCodec.format when kind == ResourceKind.quickPhrase =>
      QuickPhraseCodec.decode(file.bytes).phrases,
    _ => null,
  };
  return resources == null ? null : _prepareResourceDrafts(resources);
}

List<CatalogResource> _prepareResourceDrafts(List<CatalogResource> resources) {
  if (resources.isEmpty) return const [];
  try {
    return prepareImportedResourceDrafts(
      resources,
      null,
      ResourceCatalogSnapshot(),
    );
  } on ResourceCatalogException catch (failure) {
    throw ResourceImportException(
      failure.issue == ResourceCatalogIssue.tooLarge
          ? ResourceImportIssue.tooLarge
          : ResourceImportIssue.unrecognized,
    );
  }
}

Future<QuickPhraseImportPreview?> pickQuickPhraseImport({
  PickLocalFile pick = pickLocalFile,
}) async {
  final file = await pick(
    extensions: const ['json'],
    maxBytes: QuickPhraseCodec.maxBytes,
  );
  if (file == null) return null;
  try {
    final preview = await const ResourceImportFiles().inspect(
      file,
      ResourceKind.quickPhrase,
    );
    return QuickPhraseImportPreview(
      phrases: preview.drafts.cast<QuickPhrase>(),
      isCurrent: preview.isCurrent,
    );
  } on ResourceImportException catch (failure) {
    throw QuickPhraseExchangeException(switch (failure.issue) {
      ResourceImportIssue.tooLarge => QuickPhraseExchangeIssue.tooLarge,
      ResourceImportIssue.unreadable => QuickPhraseExchangeIssue.unreadable,
      ResourceImportIssue.unrecognized => QuickPhraseExchangeIssue.unsupported,
    });
  }
}
