// 封装局部插件执行实例的 Pigeon 回调通道、挂起事件队列与运行代次对象。
import 'dart:async';

import 'package:flutter/services.dart';

import 'android_web_host_adapter.dart';
import 'generated/web_host.g.dart' as web_host;
import 'quickjs_ng/quickjs_local_plugin_runtime.dart';
import 'web_host_port.dart';

// 每次挂载独占终态和原生停止 Future，换代后的回执只引用旧资源。
final class PluginHostRun {
  PluginHostRun(this.instance, {this.channel, this.quickJs});

  final WebHostInstance instance;
  final PluginHostBinding? channel;
  final QuickJsLocalPluginRuntime? quickJs;
  late final AndroidWebHostAdapter adapter;
  WebHostLifecycleState? terminal;
  Future<void>? stopping;
}

/// 执行实例独占的 Pigeon 控制端；分配与释放由平台管理器完成。
final class PluginHostBinding implements web_host.NyxPluginHostCallbackApi {
  PluginHostBinding(this.suffix)
    : host = web_host.NyxPluginHostApi(messageChannelSuffix: suffix) {
    // 原生创建可能在 listen 之前回调；先注册处理器，关闭状态下回错误应答。
    web_host.NyxPluginHostCallbackApi.setUp(
      this,
      messageChannelSuffix: suffix,
    );
  }

  static final _manager = web_host.NyxPluginRuntimeManagerApi();
  final String suffix;
  final web_host.NyxPluginHostApi host;
  Future<void>? _allocation;
  bool _closed = false;
  int _pending = 0;
  Future<Object?> Function(String method, String arguments)? _receive;

  Future<void> allocate() => _allocation ??= _manager.create(suffix);

  void listen(
    Future<Object?> Function(String method, String arguments) receive,
  ) {
    _receive = receive;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _receive = null;
    unawaited(_teardown());
  }

  /// 通道在进程内保持注册；关闭后回调统一回错误应答，
  /// 不再注销处理器，避免在途 Pigeon 调用收到 null 回复。
  Future<void> _teardown() async {
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (_pending > 0 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    // 原生 create/dispose 同在主线程串行提交；回收不等待可能丢失的 create 回执。
    await _manager.dispose(suffix).catchError((Object _) {});
  }

  Future<Object?> _dispatch(String method, String arguments) {
    if (_closed || _receive == null) {
      throw PlatformException(code: 'stale_or_denied');
    }
    _pending++;
    return Future<Object?>.sync(() => _receive!(method, arguments))
        .whenComplete(() => _pending--);
  }

  @override
  Future<void> state(String messageJson) async {
    await _dispatch('state', messageJson);
  }

  @override
  Future<String?> storage(String messageJson) async =>
      await _dispatch('storage', messageJson) as String?;

  @override
  Future<String> sdk(String messageJson) async =>
      (await _dispatch('sdk', messageJson) as String?) ?? 'null';

  @override
  Future<String> generation(String messageJson) async =>
      (await _dispatch('generation', messageJson) as String?) ?? '';
}

// 队列项只保留已冻结的当前 run 协议，不携带可变会话对象。
final class PluginPendingEvent {
  PluginPendingEvent({
    required this.name,
    required this.payload,
    required this.encoded,
    required this.isDraft,
  });
  final String name;
  final Map<String, Object?> payload;
  final String encoded;
  final bool isDraft;
  final result = Completer<bool>();
}

final class PluginGenerationRun {
  PluginGenerationRun(this.id);

  final int id;
  final ended = Completer<void>();

  void cancel() {
    if (!ended.isCompleted) ended.complete();
  }
}
