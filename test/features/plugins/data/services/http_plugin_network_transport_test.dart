// 验证插件 HTTP 传输的请求映射、响应边界、超时与撤销连接释放。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nyx/features/plugins/data/services/http_plugin_network_transport.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

final _request = NyxPluginNetworkRequest(
  uri: Uri.https('plugin.example', '/resource', {'q': 'value'}),
);

void main() {
  test('GET 保留地址与状态码，按 UTF-8 解码且不附带应用凭据', () async {
    final client = _TrackedClient((request) async {
      expect(request.method, 'GET');
      expect(request.url, _request.uri);
      expect(request.body, isEmpty);
      expect(request.headers, isNot(contains('authorization')));
      expect(request.headers, isNot(contains('cookie')));
      return http.Response.bytes(utf8.encode('服务暂不可用'), 503);
    });
    final transport = HttpPluginNetworkTransport(clientFactory: () => client);

    final response = await transport.send(
      _request,
      cancelled: Completer<void>().future,
    );

    expect(response.statusCode, 503);
    expect(response.body, '服务暂不可用');
    expect(transport.timeout, const Duration(seconds: 30));
    expect(client.closeCount, 1);
  });

  test('POST 原样传递请求正文', () async {
    final client = _TrackedClient((request) async {
      expect(request.method, 'POST');
      expect(request.url, _request.uri);
      expect(request.body, '{"message":"hello"}');
      return http.Response('created', 201);
    });
    final response =
        await HttpPluginNetworkTransport(clientFactory: () => client).send(
          NyxPluginNetworkRequest(
            uri: _request.uri,
            method: NyxPluginHttpMethod.post,
            body: '{"message":"hello"}',
          ),
          cancelled: Completer<void>().future,
        );

    expect(response.statusCode, 201);
    expect(response.body, 'created');
    expect(client.closeCount, 1);
  });

  test('非法 UTF-8 响应按替代字符解码', () async {
    final client = _TrackedClient((_) async {
      return http.Response.bytes([0xff, 0x61], 200);
    });
    final response = await HttpPluginNetworkTransport(
      clientFactory: () => client,
    ).send(_request, cancelled: Completer<void>().future);

    expect(response.body, '�a');
    expect(client.closeCount, 1);
  });

  test('响应恰好 2 MB 时接受，超出一字节时拒绝并释放连接', () async {
    for (final excess in [0, 1]) {
      final client = _TrackedClient((_) async {
        return http.Response.bytes(
          List.filled(HttpPluginNetworkTransport.maxResponseBytes + excess, 97),
          200,
        );
      });
      final pending = HttpPluginNetworkTransport(clientFactory: () => client)
          .send(_request, cancelled: Completer<void>().future);
      if (excess == 0) {
        expect(
          (await pending).body.length,
          HttpPluginNetworkTransport.maxResponseBytes,
        );
      } else {
        await expectLater(
          pending,
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              '插件网络响应超过 2048 KB',
            ),
          ),
        );
      }
      expect(client.closeCount, 1);
    }
  });

  test('请求超时与传输异常都释放连接', () async {
    final pendingResponse = Completer<http.Response>();
    final timeoutClient = _TrackedClient((_) => pendingResponse.future);
    await expectLater(
      HttpPluginNetworkTransport(
        clientFactory: () => timeoutClient,
        timeout: const Duration(milliseconds: 10),
      ).send(_request, cancelled: Completer<void>().future),
      throwsA(isA<TimeoutException>()),
    );
    expect(timeoutClient.closeCount, 1);
    pendingResponse.complete(http.Response('late', 200));

    final failure = http.ClientException('connection closed');
    final failedClient = _TrackedClient((_) async => throw failure);
    await expectLater(
      HttpPluginNetworkTransport(clientFactory: () => failedClient)
          .send(_request, cancelled: Completer<void>().future),
      throwsA(same(failure)),
    );
    expect(failedClient.closeCount, 1);
  });

  test('撤销立即关闭进行中的请求，结束后撤销不重复关闭连接', () async {
    final started = Completer<void>();
    final pendingResponse = Completer<http.Response>();
    final cancelled = Completer<void>();
    final client = _TrackedClient((_) {
      started.complete();
      return pendingResponse.future;
    });
    final pending = HttpPluginNetworkTransport(clientFactory: () => client)
        .send(_request, cancelled: cancelled.future);
    await started.future;
    cancelled.complete();
    await cancelled.future;
    expect(client.closeCount, 1);
    pendingResponse.complete(http.Response('late', 200));
    await pending;
    expect(client.closeCount, greaterThanOrEqualTo(1));

    final completedCancellation = Completer<void>();
    final completedClient = _TrackedClient((_) async {
      return http.Response('done', 200);
    });
    await HttpPluginNetworkTransport(clientFactory: () => completedClient)
        .send(_request, cancelled: completedCancellation.future);
    completedCancellation.complete();
    await completedCancellation.future;
    expect(completedClient.closeCount, 1);
  });

  test('同一传输为每次请求创建独立客户端', () async {
    final clients = <_TrackedClient>[];
    final transport = HttpPluginNetworkTransport(
      clientFactory: () {
        final client = _TrackedClient((_) async => http.Response('ok', 200));
        clients.add(client);
        return client;
      },
    );
    await transport.send(_request, cancelled: Completer<void>().future);
    await transport.send(_request, cancelled: Completer<void>().future);

    expect(clients, hasLength(2));
    expect(clients.map((client) => client.closeCount), [1, 1]);
  });
}

final class _TrackedClient extends MockClient {
  _TrackedClient(super.handler);

  int closeCount = 0;

  @override
  void close() {
    closeCount++;
    super.close();
  }
}
