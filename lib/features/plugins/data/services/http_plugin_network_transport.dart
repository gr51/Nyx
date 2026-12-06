// 实现插件 HTTP 传输，负责请求超时、流式大小限制与取消时释放连接。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../domain/services/nyx_plugin_sdk.dart';
import '../../domain/services/plugin_network_transport.dart';

final class HttpPluginNetworkTransport implements PluginNetworkTransport {
  const HttpPluginNetworkTransport({
    this._clientFactory,
    this.timeout = const Duration(seconds: 30),
  });

  static const maxResponseBytes = 2 * 1024 * 1024;
  final http.Client Function()? _clientFactory;
  final Duration timeout;

  @override
  Future<NyxPluginNetworkResponse> send(
    NyxPluginNetworkRequest request, {
    required Future<void> cancelled,
  }) async {
    final headers = Map<String, String>.of(request.headers);
    _validateHeaders(headers);
    final body = request.body == null ? null : utf8.encode(request.body!);
    if (body != null && body.length > maxResponseBytes) {
      throw ArgumentError('插件网络请求正文过大');
    }
    if (request.cancellationToken?.isCancelled ?? false) {
      throw const NyxPluginRpcException('cancelled');
    }
    final client = _clientFactory?.call() ?? http.Client();
    final stopped = Completer<void>();
    var finished = false;
    final cancellation =
        Future.any<void>([
          cancelled,
          if (request.cancellationToken != null)
            request.cancellationToken!.whenCancelled,
          stopped.future,
        ]).then((_) {
          if (!finished) client.close();
        });
    Future<NyxPluginNetworkResponse> exchange() async {
      // 保留显式目标来源与凭据边界；3xx 由插件读取后重新发起请求。
      final outgoing =
          http.Request(request.method.name.toUpperCase(), request.uri)
            ..followRedirects = false
            ..headers.addAll(headers);
      if (body != null) outgoing.bodyBytes = body;
      final response = await client.send(outgoing);
      if ((response.contentLength ?? 0) > maxResponseBytes) {
        throw StateError('插件网络响应超过 ${maxResponseBytes ~/ 1024} KB');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        if (bytes.length + chunk.length > maxResponseBytes) {
          throw StateError('插件网络响应超过 ${maxResponseBytes ~/ 1024} KB');
        }
        bytes.add(chunk);
      }
      return NyxPluginNetworkResponse(
        statusCode: response.statusCode,
        body: utf8.decode(bytes.takeBytes(), allowMalformed: true),
        headers: Map.unmodifiable(response.headers),
      );
    }

    try {
      return await exchange().timeout(timeout);
    } on Object {
      if (request.cancellationToken?.isCancelled ?? false) {
        throw const NyxPluginRpcException('cancelled');
      }
      rethrow;
    } finally {
      finished = true;
      stopped.complete();
      client.close();
      await cancellation;
    }
  }
}

void _validateHeaders(Map<String, String> headers) {
  if (headers.length > 64) throw ArgumentError('插件请求头过多');
  var units = 0;
  final names = <String>{};
  for (final entry in headers.entries) {
    final name = entry.key.toLowerCase();
    units += name.length + entry.value.length;
    if (!RegExp(r"^[!#$%&'*+.^_`|~0-9A-Za-z-]{1,128}$").hasMatch(entry.key) ||
        !names.add(name) ||
        entry.value.contains(RegExp(r'[\r\n\x00]')) ||
        entry.value.length > 8192 ||
        units > 32768 ||
        {
          'host',
          'content-length',
          'connection',
          'transfer-encoding',
        }.contains(name) ||
        name.startsWith('proxy-')) {
      throw ArgumentError('插件请求头无效');
    }
  }
}
