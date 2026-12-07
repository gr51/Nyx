// 调试构建把卡运行时接管标志写入应用文档目录，便于设备侧无日志观测。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

Future<void> writeTakeoverDebug(
  Map<String, Object?> values, {
  String name = 'nyx-takeover-debug.json',
}) async {
  if (!kDebugMode) return;
  try {
    final directory = await getApplicationDocumentsDirectory();
    final file = File('${directory.path}/$name');
    await file.writeAsString(
      jsonEncode({...values, 'at': DateTime.now().toIso8601String()}),
      flush: true,
    );
  } on Object {
    // 观测失败不影响请求。
  }
}
