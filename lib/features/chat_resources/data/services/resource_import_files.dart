// 选择本机的资源 JSON 文件，按资源种类转换为待保存的草稿，一个文件可带来多个。
import 'package:nyx/core/platform/local_documents.dart';

import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import '../../domain/models/resource_import.dart';
import 'st_preset_importer.dart';
import 'st_regex_importer.dart';
import 'st_worldbook_importer.dart';

final class ResourceImportFiles {
  const ResourceImportFiles({this._pick = pickLocalFile});

  static const maxFileBytes = ResourceCatalogLimits.worldbookSource;
  static final _extension = RegExp(r'\.json$', caseSensitive: false);

  final PickLocalFile _pick;

  /// Lets the user choose a file to become resources of [kind]. Empty when
  /// nothing was chosen. Throws [ResourceImportException] whenever the file
  /// cannot become any.
  Future<List<CatalogResource>> pick(ResourceKind kind) async {
    final LocalFile? file;
    try {
      file = await _pick(extensions: const ['json'], maxBytes: maxFileBytes);
    } on LocalDocumentTooLarge {
      throw const ResourceImportException(ResourceImportIssue.tooLarge);
    } on Exception {
      throw const ResourceImportException(ResourceImportIssue.unreadable);
    }
    if (file == null) return const [];
    final name = file.name.replaceFirst(_extension, '');
    return switch (kind) {
      ResourceKind.preset => [importStPreset(file.bytes, name: name)],
      ResourceKind.worldbook => [importStWorldbook(file.bytes, name: name)],
      ResourceKind.regex => importStRegexScripts(file.bytes, name: name),
      ResourceKind.quickPhrase => throw const ResourceImportException(
        ResourceImportIssue.unrecognized,
      ),
    };
  }
}
