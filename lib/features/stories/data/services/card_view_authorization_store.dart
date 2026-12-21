// 在应用文档目录持久化已授权启用卡片内置视图的会话与角色列表，避免重复弹窗询问。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:nyx/core/storage/app_state_layout.dart';
import 'package:path_provider/path_provider.dart';

final class CardViewAuthorizationStore {
  CardViewAuthorizationStore._();

  static final Set<String> _authorized = <String>{};
  static final _revoking = <String, int>{};
  static bool _loaded = false;
  static Future<void>? _loading;
  // 惰性建立写入链，避免在别的 zone 预建 Future 后跨 zone 续接。
  static Future<void>? _writes;
  // 测试重置后只在进程内记录授权，不读写真实应用文档目录。
  static bool _memoryOnly = false;

  static bool get isLoaded => _loaded;

  static bool isAuthorized({
    required String sessionId,
    required String characterId,
  }) {
    final key = 'session:$sessionId';
    return !_revoking.containsKey(key) && _authorized.contains(key);
  }

  static Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loading ??= _load().then((_) {
      _loaded = true;
    }).whenComplete(() {
      _loading = null;
    });
  }

  static Future<void> grant({
    required String sessionId,
    required String characterId,
  }) async {
    await ensureLoaded();
    await _serialize(() async {
      final key = 'session:$sessionId';
      if (_authorized.contains(key)) return;
      await _save({..._authorized, key});
      _authorized.add(key);
    });
  }

  static Future<void> revoke({
    required String sessionId,
    required String characterId,
  }) async {
    final key = 'session:$sessionId';
    _revoking.update(key, (count) => count + 1, ifAbsent: () => 1);
    try {
      await ensureLoaded();
      await _serialize(() async {
        _authorized.remove(key);
        _authorized.remove('char:$characterId');
        // 撤销立即在进程内生效，落盘失败不恢复已撤销的权限。
        await _save(_authorized);
      });
    } finally {
      final remaining = _revoking[key]! - 1;
      if (remaining == 0) {
        _revoking.remove(key);
      } else {
        _revoking[key] = remaining;
      }
    }
  }

  static void resetForTest() {
    _authorized.clear();
    _revoking.clear();
    _loaded = true;
    _loading = null;
    _writes = null;
    _memoryOnly = true;
  }

  static Future<void> _serialize(Future<void> Function() action) {
    final previous = _writes;
    final current = previous == null ? action() : previous.then((_) => action());
    _writes = current.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return current;
  }

  static Future<File> _file() async {
    final docs = await getApplicationDocumentsDirectory();
    final root = Directory.fromUri(docs.uri.resolve('$appStateDirectoryName/'));
    await root.create(recursive: true);
    return File.fromUri(root.uri.resolve('card-view-authorizations.json'));
  }

  static Future<void> _load() async {
    final file = await _file();
    if (!await file.exists()) return;
    final raw = await file.readAsString();
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      for (final item in decoded) {
        if (item is String && item.isNotEmpty) {
          _authorized.add(item);
        }
      }
    }
  }

  static Future<void> _save(Set<String> authorized) async {
    if (_memoryOnly) return;
    final file = await _file();
    final temp = File('${file.path}.${_nonce()}.tmp');
    try {
      await temp.writeAsString(jsonEncode(authorized.toList()), flush: true);
      await temp.rename(file.path);
    } catch (_) {
      if (await temp.exists()) await temp.delete();
      rethrow;
    }
  }

  static String _nonce() => List.generate(
    16,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}
