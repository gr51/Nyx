// 选择本机的资源 JSON 文件，按资源种类转换为待保存的草稿，一个文件可带来多个。
import 'package:flutter/foundation.dart' show compute;
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_resource_preparer.dart';

import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import '../../domain/repositories/resource_catalog_repository.dart';
import 'quick_phrase_codec.dart';
import 'resource_bundle_mapper.dart';
import 'st_preset_importer.dart';
import 'st_regex_importer.dart';
import 'st_worldbook_importer.dart';

import 'package:nyx/features/smart_import/data/services/smart_import_detector.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_json_probe.dart';

final class ResourceImportFiles {
  const ResourceImportFiles({this._pick = pickLocalFile});

  static const int? maxFileBytes = null;

  final PickLocalFile _pick;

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
    final native = await compute(_readNativeResources, (file, kind));
    if (native != null) return ResourceImportPreview(native);
    final resolved = await NyxImporterRegistry.instance.resolveWithLease(
      file.name,
      file.bytes,
      accepts: (result) => result.resources.any((item) => item.kind == kind),
    );
    if (resolved == null) {
      final fallback = await compute(_readBuiltinCompatResources, (file, kind));
      if (fallback != null && fallback.isNotEmpty) {
        return ResourceImportPreview(fallback);
      }
      throw const ResourceImportException(ResourceImportIssue.unrecognized);
    }
    final drafts = await compute(
      _prepareResourceDrafts,
      resolved.result.resources.where((item) => item.kind == kind).toList(),
    );
    if (!resolved.isCurrent()) {
      throw const ResourceImportException(ResourceImportIssue.unrecognized);
    }
    return ResourceImportPreview(drafts, isCurrent: resolved.isCurrent);
  }
}

List<CatalogResource>? _readNativeResources((LocalFile, ResourceKind) input) {
  final (file, kind) = input;
  final resources = switch (probeSmartJson(file.bytes).format) {
    ResourceBundleMapper.format => ResourceBundleMapper.decode(
      file.bytes,
    ).resources(kind),
    QuickPhraseCodec.format when kind == ResourceKind.quickPhrase =>
      QuickPhraseCodec.decode(file.bytes).phrases,
    _ => null,
  };
  return resources == null ? null : _prepareResourceDrafts(resources);
}

List<CatalogResource>? _readBuiltinCompatResources(
  (LocalFile, ResourceKind) input,
) {
  final (file, kind) = input;
  final clean = withoutSmartImportBom(file.bytes);
  final dot = file.name.lastIndexOf('.');
  final baseName = (dot > 0 ? file.name.substring(0, dot) : file.name).trim();
  final name = baseName.isEmpty ? 'Imported' : baseName;
  final List<CatalogResource> parsed;
  switch (kind) {
    case ResourceKind.preset:
      parsed = [importStPreset(file.bytes, name: name)];
    case ResourceKind.worldbook:
      parsed = [importStWorldbook(clean, name: name)];
    case ResourceKind.regex:
      parsed = [
        for (final rule in importStRegexScripts(clean, name: name))
          rule.copyWith(enabled: false),
      ];
    case ResourceKind.quickPhrase:
      return null;
  }
  return _prepareResourceDrafts(parsed);
}

List<CatalogResource> _prepareResourceDrafts(List<CatalogResource> resources) {
  if (resources.isEmpty) return const [];
  try {
    return prepareSmartImportResourceDrafts(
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
