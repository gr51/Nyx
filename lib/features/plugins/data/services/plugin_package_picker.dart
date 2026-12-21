// 选择本地插件专用包并分块读取，不复用聊天资源或通用文档导入器。
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';


typedef PickPluginPackage = Future<Uint8List?> Function();

Future<Uint8List?> pickPluginPackage() async {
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
  final buffer = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    buffer.add(chunk);
  }
  return buffer.takeBytes();
}
