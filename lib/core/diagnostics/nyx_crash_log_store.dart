// 采集并持久化未捕获异常与崩溃摘要，自动脱敏凭据并限制日志文件体积。
import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

final class NyxCrashLogStore {
  NyxCrashLogStore._();

  static final NyxCrashLogStore instance = NyxCrashLogStore._();

  static const int maxBytes = 256 * 1024;
  static const int maxEntryChars = 8192;

  static final RegExp _bearerSecret = RegExp(
    r'Bearer\s+[A-Za-z0-9._\-+/=]{8,}',
    caseSensitive: false,
  );
  static final RegExp _apiKeyValue = RegExp(
    r'((?:api[_-]?key|authorization|token|secret)\s*[:=]\s*["\x27]?)([^\s,"\x27&;}{]{6,})',
    caseSensitive: false,
  );
  static final RegExp _skToken = RegExp(r'\bsk-[A-Za-z0-9_\-]{12,}\b');

  Future<void> _writeQueue = Future<void>.value();
  Directory? _cachedDir;

  Future<Directory> _diagnosticsDir() async {
    final cached = _cachedDir;
    if (cached != null) return cached;
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}${Platform.pathSeparator}diagnostics');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cachedDir = dir;
    return dir;
  }

  Future<File> _dartLogFile() async {
    final dir = await _diagnosticsDir();
    return File('${dir.path}${Platform.pathSeparator}crash-log-v1.log');
  }

  Future<File> _androidLogFile() async {
    final dir = await _diagnosticsDir();
    return File('${dir.path}${Platform.pathSeparator}android-crash-v1.log');
  }

  /// 脱敏常见密钥与令牌，避免凭据写入本地诊断文件。
  static String redact(String raw) {
    return raw
        .replaceAll(_bearerSecret, 'Bearer [REDACTED]')
        .replaceAllMapped(_apiKeyValue, (m) => '${m[1]}[REDACTED]')
        .replaceAll(_skToken, 'sk-[REDACTED]');
  }

  /// 异步追加一条错误记录，永不向外抛出二次异常。
  void record(String source, Object error, StackTrace? stack) {
    final timestamp = DateTime.now().toUtc().toIso8601String();
    final buffer = StringBuffer()
      ..writeln('=== [$timestamp] $source ===')
      ..writeln(error.toString());
    if (stack != null && stack.toString().trim().isNotEmpty) {
      buffer.writeln(stack.toString());
    }
    buffer.writeln();
    var entry = redact(buffer.toString());
    if (entry.length > maxEntryChars) {
      entry = '${entry.substring(0, maxEntryChars)}\n...[truncated]\n\n';
    }
    _writeQueue = _writeQueue.then((_) => _append(entry)).catchError((_) {});
  }

  Future<void> _append(String entry) async {
    try {
      final file = await _dartLogFile();
      if (await file.exists()) {
        final length = await file.length();
        if (length + entry.length > maxBytes) {
          final existing = await file.readAsString();
          final keepFrom = existing.length ~/ 2;
          final boundary = existing.indexOf('\n=== [', keepFrom);
          final trimmed = boundary >= 0
              ? existing.substring(boundary + 1)
              : existing.substring(keepFrom);
          await file.writeAsString('$trimmed$entry', flush: true);
          return;
        }
      }
      await file.writeAsString(entry, mode: FileMode.append, flush: true);
    } catch (_) {
      // 诊断写入失败时静默降级，避免触发级联崩溃。
    }
  }

  /// 读取合并后的 Dart 与 Android 原生崩溃日志。
  Future<String> readAll() async {
    await _writeQueue;
    final parts = <String>[];
    for (final loader in [_dartLogFile, _androidLogFile]) {
      try {
        final file = await loader();
        if (await file.exists()) {
          final text = (await file.readAsString()).trim();
          if (text.isNotEmpty) {
            parts.add(redact(text));
          }
        }
      } catch (_) {
        // 单个日志文件不可读时跳过。
      }
    }
    return parts.join('\n\n');
  }

  Future<void> clear() async {
    await _writeQueue;
    for (final loader in [_dartLogFile, _androidLogFile]) {
      try {
        final file = await loader();
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
  }
}
