// 管理聊天会话的兼容路由、启动确认和快照回调。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/tavern_kernel/data/services/st_compat_runtime_bridge.dart';
import 'package:nyx/features/tavern_kernel/domain/models/st_compat_bundle.dart';
import 'package:nyx/features/tavern_kernel/presentation/pages/st_compat_runtime_page.dart';

import '../../domain/services/runtime_mode_switcher.dart';
import '../../domain/services/session_runtime_coordinator.dart';

/// 由兼容包宿主提供已校验的资源和按会话绑定的 WebView 配置。
final class ChatStRuntimeConfiguration {
  const ChatStRuntimeConfiguration({
    this.bundle,
    this.jsr,
    this.extensions = const [],
    this.webView,
    this.onDownloadBundle,
    this.onPrepareJsr,
    this.isGenerating,
  });

  final StCompatBundleManifest? bundle;
  final JsrBundleDescriptor? jsr;
  final List<StExtensionEntry> extensions;
  final StCompatWebViewConfiguration? webView;
  final Future<void> Function()? onDownloadBundle;
  final Future<void> Function()? onPrepareJsr;
  final bool Function()? isGenerating;
}

final class ChatStRuntimeHost {
  ChatStRuntimeHost({this.configuration});

  final ValueListenable<ChatStRuntimeConfiguration>? configuration;
  MaterialPageRoute<void>? _route;
  Future<void> Function(bool frozen)? _freezeRuntime;
  bool get isGenerating => configuration?.value.isGenerating?.call() ?? false;
  bool get hasInstalledBundle =>
      configuration?.value.bundle?.isUsable ?? false;

  Future<void> setFrozen(bool frozen) async {
    await _freezeRuntime?.call(frozen);
  }

  Iterable<String> get initialEnabledExtensions =>
      (configuration?.value.extensions ?? const <StExtensionEntry>[])
          .where((entry) => entry.enabled)
          .map((entry) => entry.id);

  Future<void> open(
    NavigatorState navigator,
    SessionRuntimeCoordinator coordinator,
    RuntimeSwitchState state,
    StCompatRuntimeSnapshot? snapshot, {
    bool restoring = false,
    bool requireRunning = false,
  }) async {
    final existing = _route;
    if (existing != null) {
      if (existing.isActive) return;
      await existing.completed;
    }
    final config = configuration;
    if (requireRunning && !hasInstalledBundle) {
      throw StateError('尚未安装酒馆兼容包');
    }
    final startup = Completer<bool>();
    void reportStartup(bool started) {
      if (!startup.isCompleted) startup.complete(started);
    }

    // 启动时使用待提交状态；提交后的扩展操作才读取已发布的状态。
    final enabled = ValueNotifier<Set<String>>(
      state.enabledStExtensionIds.toSet(),
    );
    var acceptCallbacks = true;
    Widget page(ChatStRuntimeConfiguration config) =>
        ValueListenableBuilder<Set<String>>(
          valueListenable: enabled,
          builder: (context, ids, _) => StCompatRuntimePage(
            sessionId: state.sessionId,
            bundle: config.bundle,
            jsr: config.jsr,
            extensions: [
              for (final entry in config.extensions)
                entry.copyWith(enabled: ids.contains(entry.id)),
            ],
            webViewConfiguration: config.webView,
            buildWebView: config.webView == null
                ? (_, mount) {
                    mount.onLoadFailed();
                    return const SizedBox.shrink();
                  }
                : null,
            loadSnapshot: (_) async {
              final saved = coordinator.compatibilitySnapshot ?? snapshot;
              return saved == null
                  ? null
                  : (snapshot: saved, processRecreated: restoring);
            },
            saveSnapshot: (value) async {
              if (!acceptCallbacks) return;
              await coordinator.saveCompatibilitySnapshot(
                value,
                modeRevision: state.sessionRevision,
              );
            },
            onDownloadBundle: config.onDownloadBundle ??
                () async => throw StateError('尚无兼容包下载来源'),
            onPrepareJsr: config.onPrepareJsr,
            onSetExtensionEnabled: (id, value) async {
              if (!acceptCallbacks || isGenerating) {
                throw StateError('当前无法变更扩展');
              }
              await coordinator.setStExtensionEnabled(
                id,
                value,
                modeRevision: state.sessionRevision,
              );
              if (acceptCallbacks) {
                enabled.value = coordinator.state.enabledStExtensionIds.toSet();
              }
            },
            onStartup: (started) =>
                reportStartup(started && (!requireRunning || config.bundle != null)),
            onRegisterFreeze: (freeze) => _freezeRuntime = freeze,
          ),
        );

    final route = MaterialPageRoute<void>(
      builder: (_) => config == null
          ? page(const ChatStRuntimeConfiguration())
          : ValueListenableBuilder<ChatStRuntimeConfiguration>(
              valueListenable: config,
              builder: (_, value, _) => page(value),
            ),
    );
    try {
      final popped = navigator.push(route);
      _route = route;
      unawaited(popped.then<void>((_) => reportStartup(false)));
      unawaited(route.completed.then<void>((_) {
        acceptCallbacks = false;
        _freezeRuntime = null;
        enabled.dispose();
        if (identical(_route, route)) _route = null;
      }));
      final started = await startup.future.timeout(const Duration(seconds: 20));
      if (!started) throw StateError('无法启动酒馆兼容运行态');
    } catch (_) {
      if (identical(_route, route)) {
        await close();
      } else if (acceptCallbacks) {
        acceptCallbacks = false;
        enabled.dispose();
      }
      rethrow;
    }
  }

  Future<void> close() async {
    final route = _route;
    if (route == null) return;
    if (route.isActive) route.navigator?.removeRoute(route);
    await route.completed;
  }
}
