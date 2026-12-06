// 验证聊天原生插件宿主的网络注入、会话检查、撤销信号与缺省 HTTP 路径。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/domain/services/plugin_network_transport.dart';
import 'package:nyx/features/stories/presentation/services/chat_native_plugin_host.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/chat_session_storage_fixture.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';

const _sessionId = 'session-network';
const _otherSessionId = 'session-network-other';
const _response = NyxPluginNetworkResponse(statusCode: 201, body: 'injected');
final _request = NyxPluginNetworkRequest(
  uri: Uri.https('plugin.example', '/resource'),
  method: NyxPluginHttpMethod.post,
  body: 'payload',
);
final _stale = isA<PluginStateException>().having(
  (error) => error.issue,
  'issue',
  PluginStateIssue.stale,
);

void main() {
  test('注入传输收到原始请求与插件撤销信号，宿主原样返回响应', () async {
    final transport = _RecordingTransport();
    final fixture = await _host(networkTransport: transport);

    final response = await fixture.plugin.network.request(_request);

    expect(transport.requests, [same(_request)]);
    expect(transport.cancellations.single, same(fixture.plugin.revoked));
    expect(response, same(_response));
  });

  test('会话失效时在传输前拒绝请求，处理中失效则拒绝迟到响应', () async {
    var current = true;
    final pendingResponse = Completer<NyxPluginNetworkResponse>();
    final transport = _RecordingTransport(
      response: () => pendingResponse.future,
    );
    final fixture = await _host(
      networkTransport: transport,
      isCurrent: () => current,
    );
    final pending = fixture.plugin.network.request(_request);
    final rejected = expectLater(pending, throwsA(_stale));
    await transport.started.future;

    current = false;
    expect(fixture.plugin.isCurrent, isTrue);
    pendingResponse.complete(_response);
    await rejected;

    await expectLater(
      fixture.plugin.network.request(_request),
      throwsA(_stale),
    );
    expect(transport.requests, hasLength(1));
  });

  test('切换会话触发传输撤销信号，并拒绝旧会话的迟到响应', () async {
    final pendingResponse = Completer<NyxPluginNetworkResponse>();
    final transport = _RecordingTransport(
      response: () => pendingResponse.future,
    );
    final fixture = await _host(networkTransport: transport);
    final rejected = expectLater(
      fixture.plugin.network.request(_request),
      throwsA(_stale),
    );
    await transport.started.future;

    fixture.model.openSession(_otherSessionId);
    await transport.cancellations.single;
    expect(fixture.host.isCurrent, isFalse);
    expect(fixture.plugin.isCurrent, isFalse);
    pendingResponse.complete(_response);
    await rejected;

    await expectLater(
      fixture.plugin.network.request(_request),
      throwsA(_stale),
    );
    expect(transport.requests, hasLength(1));
  });

  test('未注入网络端口时仍使用现有 HTTP 请求路径并关闭客户端', () async {
    final client = _DefaultClient((request) async {
      expect(request.method, 'POST');
      expect(request.url, _request.uri);
      expect(request.body, 'payload');
      return http.Response('default-http', 202);
    });
    final fixture = await _host();

    final response = await http.runWithClient(
      () => fixture.plugin.network.request(_request),
      () => client,
    );

    expect(response.statusCode, 202);
    expect(response.body, 'default-http');
    expect(client.closed, isTrue);
  });
}

Future<
  ({
    ChatNativePluginHost host,
    ChatViewModel model,
    NyxPluginHostContext plugin,
  })
>
_host({
  PluginNetworkTransport? networkTransport,
  bool Function()? isCurrent,
}) async {
  final sessions = MemoryChatSessionRepository();
  sessions.records[_sessionId] = storageSnapshot(id: _sessionId);
  sessions.records[_otherSessionId] = storageSnapshot(id: _otherSessionId);
  final generation = MemoryChatGenerationRepository();
  final model = ChatViewModel(
    connections: MemoryModelConnectionRepository(),
    generation: generation,
    sessions: sessions,
  );
  await model.ready;
  model.openSession(_sessionId);
  late NyxPluginHostContext plugin;
  final host = ChatNativePluginHost(
    model: model,
    sessionId: _sessionId,
    states: _States(),
    tables: () => null,
    context: () => throw UnsupportedError('网络请求不使用界面'),
    isCurrent: isCurrent ?? () => true,
    networkTransport: networkTransport,
    plugins: [
      ChatNativePluginRegistration(
        release: NyxPluginRelease(
          manifest: PluginManifestV2(
            id: 'network-owner',
            name: '网络测试插件',
            version: '1.0.0',
            minAppVersion: '0.0.0',
            contributions: PluginContributionManifest(
              permissions: const {'network.request'},
            ),
          ),
          digest: 'a' * 64,
        ),
        start: (_, context) => plugin = context,
      ),
    ],
  );
  addTearDown(() async {
    host.dispose();
    model.dispose();
    await generation.dispose();
  });
  await host.start();
  return (host: host, model: model, plugin: plugin);
}

final class _RecordingTransport implements PluginNetworkTransport {
  _RecordingTransport({this.response});

  final Future<NyxPluginNetworkResponse> Function()? response;
  final requests = <NyxPluginNetworkRequest>[];
  final cancellations = <Future<void>>[];
  final started = Completer<void>();

  @override
  Future<NyxPluginNetworkResponse> send(
    NyxPluginNetworkRequest request, {
    required Future<void> cancelled,
  }) {
    requests.add(request);
    cancellations.add(cancelled);
    if (!started.isCompleted) started.complete();
    return response?.call() ?? Future.value(_response);
  }
}

final class _DefaultClient extends MockClient {
  _DefaultClient(super.handler);

  bool closed = false;

  @override
  void close() {
    closed = true;
    super.close();
  }
}

final class _States extends Fake implements PluginSessionStateRepository {
  @override
  Future<Map<String, String>> read(PluginStateScope scope) async => const {};
}
