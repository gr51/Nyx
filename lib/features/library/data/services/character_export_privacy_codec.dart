// 按精确定位字段清理导出副本中的本地引用，保留作者正文、变量和未知扩展。
import '../../domain/models/character_export.dart';

const _localLocatorFields = {
  'portraitPath',
  'portrait_path',
  'localPath',
  'local_path',
  'filePath',
  'file_path',
  'diskPath',
  'disk_path',
  'documentPath',
  'document_path',
  'sourcePath',
  'source_path',
};
const _resourceLocationFields = {'uri', 'url', 'path', 'src', 'href'};
final _windowsPath = RegExp(r'^[a-zA-Z]:[\\/]');
final _privateDevicePath = RegExp(
  r'^/(?:data|storage|sdcard|Users|home|private|var|tmp|mnt|Volumes|etc)(?:/|$)',
);

/// 调用方传入独立的 JSON 副本；定位字段的整个值为本地路径时才清理。
/// 不按 token、secret、password 等作者可用的键名或正文内容猜测私有状态。
void removeCharacterExportLocalLocators(Object? value, {int depth = 0}) {
  if (depth > 128) {
    throw const CharacterExportException(CharacterExportIssue.invalidCard);
  }
  if (value is Map<String, dynamic>) {
    // 使用键快照，允许清理当前对象而不影响其余作者字段。
    for (final key in value.keys.toList(growable: false)) {
      final child = value[key];
      if (child is String) {
        if (_localLocatorFields.contains(key) &&
            _isLocalLocator(child, explicitFilePath: true)) {
          value.remove(key);
          continue;
        }
        if (_resourceLocationFields.contains(key.toLowerCase()) &&
            _isLocalLocator(child)) {
          value[key] = '';
          continue;
        }
      }
      removeCharacterExportLocalLocators(child, depth: depth + 1);
    }
  } else if (value is List) {
    for (final child in value) {
      removeCharacterExportLocalLocators(child, depth: depth + 1);
    }
  }
}

bool _isLocalLocator(String value, {bool explicitFilePath = false}) {
  final text = value.trim();
  if (_windowsPath.hasMatch(text) || text.startsWith(r'\\')) return true;
  // 通用资源地址保留 /api、/assets 与 //cdn 等网页路径。
  if (_privateDevicePath.hasMatch(text) ||
      (explicitFilePath && text.startsWith('/') && !text.startsWith('//'))) {
    return true;
  }
  final scheme = Uri.tryParse(text)?.scheme.toLowerCase();
  return scheme == 'file' || scheme == 'content';
}
