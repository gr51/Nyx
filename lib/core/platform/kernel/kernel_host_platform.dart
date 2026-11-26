// 将单次运行的 RPC 传输绑定到 Android 专用内核视图及严格作用域通道。
import 'dart:math';

import 'package:flutter/services.dart';

const kernelHostViewType = 'app.nyx/kernel_host';

final class KernelHostScope {
  KernelHostScope({required this.sessionId, required this.epoch})
      : frameId = 'f:${List.generate(24, (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0')).join()}' {
    if (RegExp(r'^session-[a-z0-9-]{1,96}$').stringMatch(sessionId) != sessionId ||
        epoch < 0 || epoch > 9007199254740991) {
      throw ArgumentError('Invalid kernel scope');
    }
  }

  final String sessionId;
  final int epoch;
  final String frameId;
  Map<String, Object> toMap() => {'sessionId': sessionId, 'epoch': epoch, 'frameId': frameId};
  bool matches(Object? value) => value is Map && value['sessionId'] == sessionId &&
      value['epoch'] == epoch && value['frameId'] == frameId;
}

abstract interface class KernelHostTransport {
  Future<bool> start({
    required int viewId,
    required KernelHostScope scope,
    required Set<String> features,
    required Future<String> Function(String) receive,
    required void Function() onClosed,
  });
  Future<bool> send(String raw);
  Future<void> close();
}

final class KernelHostPlatform implements KernelHostTransport {
  MethodChannel? _channel;
  KernelHostScope? _scope;
  bool _closed = false;
  bool _notified = false;
  Future<void>? _closing;
  void Function()? _onClosed;

  @override
  Future<bool> start({
    required int viewId,
    required KernelHostScope scope,
    required Set<String> features,
    required Future<String> Function(String) receive,
    required void Function() onClosed,
  }) async {
    if (_closed || _channel != null || viewId < 0) return false;
    final channel = MethodChannel('$kernelHostViewType/$viewId');
    _channel = channel;
    _scope = scope;
    _onClosed = onClosed;
    channel.setMethodCallHandler((call) async {
      if (_closed || !identical(_channel, channel) || !scope.matches(call.arguments)) return null;
      if (call.method == 'closed') {
        _notifyClosed();
        await close();
        return null;
      }
      final arguments = call.arguments;
      if (call.method != 'receive' || arguments is! Map || arguments['raw'] is! String) return null;
      final response = await receive(arguments['raw'] as String);
      if (_closed || !identical(_channel, channel)) return null;
      return {...scope.toMap(), 'raw': response};
    });
    try {
      final accepted = await channel.invokeMethod<bool>('start', {
        ...scope.toMap(), 'features': features.toList()..sort(),
      }).timeout(const Duration(seconds: 15));
      if (accepted == true && !_closed && identical(channel, _channel)) return true;
    } catch (_) {
      // 固定失败；不向内核返回原生错误或业务正文。
    }
    _notifyClosed();
    await close();
    return false;
  }

  @override
  Future<bool> send(String raw) async {
    final channel = _channel;
    final scope = _scope;
    if (_closed || channel == null || scope == null) return false;
    try {
      final accepted = await channel.invokeMethod<bool>('send', {
        ...scope.toMap(), 'raw': raw,
      }).timeout(const Duration(seconds: 10));
      return accepted == true && !_closed && identical(channel, _channel);
    } catch (_) {
      return false;
    }
  }

  void _notifyClosed() {
    if (_notified) return;
    _notified = true;
    try { _onClosed?.call(); } catch (_) {}
  }

  @override
  Future<void> close() {
    if (_closing != null) return _closing!;
    _closed = true;
    final channel = _channel;
    final scope = _scope;
    _channel = null;
    _scope = null;
    _onClosed = null;
    channel?.setMethodCallHandler(null);
    return _closing = _closeNative(channel, scope);
  }

  Future<void> _closeNative(MethodChannel? channel, KernelHostScope? scope) async {
    if (channel == null || scope == null) return;
    try {
      await channel.invokeMethod<void>('close', scope.toMap()).timeout(const Duration(seconds: 2));
    } catch (_) {
      // Dart 租约与 handler 已本地撤销；Android 生命周期独立回收视图。
    }
  }
}
