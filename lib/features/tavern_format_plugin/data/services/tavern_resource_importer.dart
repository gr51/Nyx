// 把现有 ST 预设、世界书、正则解析器包装成插件导入器，返回待确认的 Nyx 资源。
import 'dart:typed_data';

import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/smart_import/data/services/smart_import_parser.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_detection.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_preview.dart';

/// 只认酒馆资源文件；角色卡、聊天记录等其余种类返回 null，交给其他导入器。
final class TavernResourceImporter implements NyxImporter {
  const TavernResourceImporter();

  static const maxBytes = 16 * 1024 * 1024;
  static const _kinds = {
    SmartImportKind.preset,
    SmartImportKind.worldbook,
    SmartImportKind.regex,
  };

  @override
  String get id => 'st-resources';

  @override
  String get label => '酒馆预设、世界书与正则';

  @override
  int get priority => 0;

  @override
  NyxImportResult? tryImport(String fileName, List<int> bytes) {
    if (bytes.isEmpty || bytes.length > maxBytes) return null;
    final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    final SmartImportPreview preview;
    try {
      preview = parseSmartImport(data, fileName: fileName);
    } on Object {
      // 无法识别或解析失败的文件交给其他导入器，不在这里报错。
      return null;
    }
    if (!_kinds.contains(preview.kind) || preview.resources.isEmpty) {
      return null;
    }
    return NyxImportResult(resources: preview.resources);
  }
}
