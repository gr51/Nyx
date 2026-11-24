// 选择本地插件专用包并分块限量读取，不复用聊天资源或通用文档导入器。
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

import '../../domain/models/plugin_package.dart';
import 'plugin_archive_validator.dart';

typedef PickPluginPackage = Future<Uint8List?> Function();

Future<Uint8List?> pickPluginPackage() async {
  final limit = const PluginPackageLimits().archiveBytes;
  final file = await openFile(
    acceptedTypeGroups: [
      const XTypeGroup(
        label: '插件包',
        extensions: ['tpg', 'nyxplugin', 'zip'],
        mimeTypes: ['application/zip', 'application/octet-stream'],
      ),
    ],
  );
  if (file == null) return null;
  if (await file.length() > limit) {
    throw const PluginPackageException('size', '插件包超过大小上限');
  }
  final buffer = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    if (chunk.length > limit - buffer.length) {
      throw const PluginPackageException('size', '插件包超过大小上限');
    }
    buffer.add(chunk);
  }
  return buffer.takeBytes();
}
