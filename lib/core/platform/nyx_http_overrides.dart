// 为 Dart HTTP 客户端同步 Android 系统代理并设定通用 User-Agent，避免直连或默认头被上游限流。
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class NyxHttpOverrides extends HttpOverrides {
  NyxHttpOverrides._();

  static const _channel = MethodChannel('app.nyx/network_proxy');
  static const _defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
  static String? _systemProxy;
  static bool _installed = false;
  static bool _loggedSync = false;

  static Future<void> installAndSync() async {
    if (!_installed) {
      _installed = true;
      HttpOverrides.global = NyxHttpOverrides._();
    }
    await refreshSystemProxy();
  }

  static Future<void> refreshSystemProxy() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      _systemProxy = null;
      return;
    }
    try {
      final raw = await _channel
          .invokeMethod<String>('getHttpProxy')
          .timeout(const Duration(milliseconds: 250));
      final normalized = _normalizeProxy(raw);
      if (_systemProxy != normalized || !_loggedSync) {
        _loggedSync = true;
        // ignore: avoid_print
        print(
          'NyxHttpOverrides: hasProxy=${normalized != null} '
          'port=${normalized?.split(':').last ?? '-'}',
        );
      }
      _systemProxy = normalized;
    } catch (_) {
      // 保留上一次有效代理或回退直连，避免通道异常阻塞网络请求。
    }
  }

  static String? _normalizeProxy(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    final idx = trimmed.lastIndexOf(':');
    if (idx <= 0 || idx == trimmed.length - 1) return null;
    final host = trimmed.substring(0, idx).trim();
    final port = int.tryParse(trimmed.substring(idx + 1).trim());
    if (host.isEmpty || port == null || port < 1 || port > 65535) return null;
    return '$host:$port';
  }

  static bool _isLoopbackHost(String host) {
    final lower = host.toLowerCase();
    return lower == 'localhost' ||
        lower == '127.0.0.1' ||
        lower == '::1' ||
        lower == '[::1]';
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.userAgent = _defaultUserAgent;
    client.findProxy = (url) => findProxyFromEnvironment(url, Platform.environment);
    return client;
  }

  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) {
    final proxy = _systemProxy;
    if (proxy != null && !_isLoopbackHost(url.host)) {
      return 'PROXY $proxy; DIRECT';
    }
    return super.findProxyFromEnvironment(url, environment);
  }
}
