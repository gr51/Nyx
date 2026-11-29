// 在应用文档目录持久化已授权启用卡片内置视图的会话与角色列表，避免重复弹窗询问。
import 'dart:convert';
import 'dart:io';

import 'package:nyx/core/storage/app_state_layout.dart';
import 'package:path_provider/path_provider.dart';

final class CardViewAuthorizationStore {
  CardViewAuthorizationStore._();

  static final Set<String> _authorized = <String>{};
  static bool _loaded = false;
  static Future<void>? _loading;

  static bool get isLoaded => _loaded;

  static bool isAuthorized({
    required String sessionId,
    required String characterId,
  }) => _authorized.contains('session:$sessionId');

  static Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loading ??= _load().whenComplete(() {
      _loaded = true;
      _loading = null;
    });
  }

  static Future<void> grant({
    required String sessionId,
    required String characterId,
  }) async {
    await ensureLoaded();
    final addedSession = _authorized.add('session:$sessionId');
    if (!addedSession) return;
    await _save();
  }

  static Future<void> revoke({
    required String sessionId,
    required String characterId,
  }) async {
    final removedSession = _authorized.remove('session:$sessionId');
    final removedChar = _authorized.remove('char:$characterId');
    if (!removedSession && !removedChar) return;
    await _save();
  }

  static void resetForTest() {
    _authorized.clear();
    _loaded = true;
    _loading = null;
  }
  static Future<File?> _file() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final root = Directory.fromUri(docs.uri.resolve('$appStateDirectoryName/'));
      if (!await root.exists()) {
        await root.create(recursive: true);
      }
      return File.fromUri(root.uri.resolve('card-view-authorizations.json'));
    } catch (_) {
      return null;
    }
  }

  static Future<void> _load() async {
    try {
      final file = await _file();
      if (file == null || !await file.exists()) return;
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        for (final item in decoded) {
          if (item is String && item.isNotEmpty) {
            _authorized.add(item);
          }
        }
      }
    } catch (_) {
      // 忽略损坏的授权缓存文件，下次确认后会重新写入。
    }
  }

  static Future<void> _save() async {
    try {
      final file = await _file();
      if (file == null) return;
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(_authorized.toList()), flush: true);
      await temp.rename(file.path);
    } catch (_) {
      // 内存已记录本次授权，磁盘写入失败不影响当前会话继续使用。
    }
  }
}
