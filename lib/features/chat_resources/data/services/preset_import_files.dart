// 选择本机的预设 JSON 文件并转换为待保存的预设草稿。
import 'package:nyx/core/platform/local_documents.dart';

import '../../domain/models/preset_import.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import 'st_preset_importer.dart';

final class PresetImportFiles {
  const PresetImportFiles({this._pick = pickLocalFile});

  static const maxFileBytes = 2 * 1024 * 1024;
  static final _extension = RegExp(r'\.json$', caseSensitive: false);

  final PickLocalFile _pick;

  /// Null when nothing was chosen. Throws [PresetImportException] otherwise
  /// whenever the file cannot become a preset.
  Future<Preset?> pick() async {
    final LocalFile? file;
    try {
      file = await _pick(extensions: const ['json'], maxBytes: maxFileBytes);
    } on LocalDocumentTooLarge {
      throw const PresetImportException(PresetImportIssue.tooLarge);
    } on Exception {
      throw const PresetImportException(PresetImportIssue.unreadable);
    }
    if (file == null) return null;
    return importStPreset(
      file.bytes,
      name: file.name.replaceFirst(_extension, ''),
    );
  }
}
