// 持久化应用语言偏好（system / zh / en）到本地文件。
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/storage/app_state_layout.dart';
import 'package:path_provider/path_provider.dart';

class AppLocaleController extends ValueNotifier<AppLanguage> {
  AppLocaleController({
    Future<Directory> Function() documentsDirectory =
        getApplicationDocumentsDirectory,
  }) : _documentsDirectory = documentsDirectory,
       super(defaultAppLanguage) {
    ready = _load();
  }

  static const _fileName = 'app-language.txt';

  final Future<Directory> Function() _documentsDirectory;
  late final Future<void> ready;

  Future<File> _file() async {
    final root = await _documentsDirectory();
    return File('${root.path}/$appStateDirectoryName/$_fileName');
  }

  Future<void> _load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final raw = (await file.readAsString()).trim();
      for (final lang in AppLanguage.values) {
        if (lang.name == raw) {
          value = lang;
          return;
        }
      }
    } catch (_) {
      // 忽略损坏或不可读的语言文件，保持默认跟随系统。
    }
  }

  Future<void> setLanguage(AppLanguage language) async {
    if (value == language) return;
    value = language;
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(language.name, flush: true);
      await tmp.rename(file.path);
    } catch (_) {
      // 持久化失败不阻断当前会话切换。
    }
  }
}
