// 在应用层协调用量账本后台排空与受控退出，先停止生成生产者再等待持久化关闭。
import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/plugins/domain/models/nyx_generation_options.dart';
import 'package:nyx/features/stories/domain/repositories/plugin_model_generation_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_event.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/repositories/chat_generation_repository.dart';
import 'package:nyx/features/usage_stats/domain/repositories/usage_stats_repository.dart';

/// 与应用根同寿命；stopProducers 须封闭全部生成入口并等待取消或完成记账。
/// 受控退出先 await shutdown，再销毁依赖；dispose 仅注销观察者。
final class UsageStatsLifecycleAdapter with WidgetsBindingObserver {
  UsageStatsLifecycleAdapter({
    required this.lifecycle,
    required this.stopProducers,
    required this.onFailure,
    required this.canFlush,
    this.closeRepositories,
    WidgetsBinding? binding,
  }) : _binding = binding ?? WidgetsBinding.instance;

  UsageStatsLifecycle lifecycle;
  final Future<void> Function() stopProducers;
  final bool Function() canFlush;
  final Future<void> Function()? closeRepositories;
  // 只传递固定操作名，避免底层异常暴露文档路径或请求信息。
  final void Function(String operation) onFailure;
  final WidgetsBinding _binding;
  Future<void>? _shutdown;
  bool _attached = false;
  bool _disposed = false;
  bool _closed = false;

  void attach() {
    if (_disposed || _closed) throw StateError('Usage lifecycle is closed');
    if (_attached) return;
    _binding.addObserver(this);
    _attached = true;
  }

  Future<void> initialize() => lifecycle.initialize();

  Future<void> flush() {
    if (!canFlush() || _shutdown != null || _closed || _disposed) {
      return Future<void>.value();
    }
    return lifecycle.flush();
  }

  /// 仅接收已初始化且已在恢复租约中冻结的新代。
  void replaceLifecycle(UsageStatsLifecycle next) {
    if (_shutdown != null || _closed || _disposed) {
      throw StateError('Usage lifecycle is closing');
    }
    lifecycle = next;
  }

  /// 退出回执最多等待 30 秒，超时后原任务和冻结状态仍由本适配器持有。
  Future<void> shutdown() => _awaitShutdown(drainShutdown());

  /// 销毁依赖前等待真实关闭；重入复用原任务，实际失败后才允许重新启动。
  Future<void> drainShutdown() {
    if (_closed) return Future<void>.value();
    final existing = _shutdown;
    if (existing != null) return existing;
    final completion = Completer<void>();
    _shutdown = completion.future;
    Future<void>.sync(() async {
      await stopProducers();
      final current = lifecycle;
      await current.drainForBackup();
      await current.flush();
      await current.close();
      await closeRepositories?.call();
    }).then<void>(
      (_) {
        _closed = true;
        completion.complete();
      },
      onError: (Object error, StackTrace stack) {
        _shutdown = null;
        completion.completeError(error, stack);
      },
    );
    return completion.future;
  }

  Future<void> _awaitShutdown(Future<void> operation) => operation.timeout(
    const Duration(seconds: 30),
    onTimeout: () => throw TimeoutException('Application shutdown is pending'),
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed || _closed || _shutdown != null) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(
        Future<void>.sync(flush)
            .catchError((Object _, StackTrace _) => _reportFailure('flush')),
      );
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    try {
      await shutdown();
      return AppExitResponse.exit;
    } catch (_) {
      _reportFailure('shutdown');
      return AppExitResponse.cancel;
    }
  }

  void _reportFailure(String operation) {
    try {
      onFailure(operation);
    } catch (_) {
      // 提示通道异常不改变退出取消结果，也不制造无人接收的后台错误。
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_attached) {
      _binding.removeObserver(this);
      _attached = false;
    }
  }
}

/// 在账本冻结前同步取消普通、路由及插件 HTTP 尝试，旧代永久拒绝新生成。
final class UsageStatsGenerationProducer
    implements
        ChatGenerationRepository,
        ChatGenerationDefaults,
        ChatGenerationByteLimit,
        PluginModelGenerationPort,
        PluginDetailedModelGenerationPort,
        BackupWriterLifecycleOwner {
  UsageStatsGenerationProducer(this.delegate);

  final ChatGenerationRepository delegate;
  final Set<_TrackedUsageGeneration> _active = {};
  bool _paused = false;
  bool _retired = false;

  @override
  int get maxTokens => delegate is ChatGenerationDefaults
      ? (delegate as ChatGenerationDefaults).maxTokens
      : 1024;
  @override
  int get maxRequestBytes => delegate is ChatGenerationByteLimit
      ? (delegate as ChatGenerationByteLimit).maxRequestBytes
      : 1024 * 1024;

  ChatGeneration _accept(ChatGeneration Function() create) {
    if (_paused || _retired) throw StateError('Generation is paused');
    final operation = create();
    // 自定义 delegate 可能在构造期间重入冻结。
    if (_paused || _retired) {
      operation.cancel();
      throw StateError('Generation is paused');
    }
    final tracked = _TrackedUsageGeneration(operation, _active.remove);
    _active.add(tracked);
    return tracked;
  }

  @override
  ChatGeneration generate({
    required ModelConnection connection,
    required List<ChatMessage> messages,
    SamplingParameters sampling = const SamplingParameters(),
  }) => _accept(
    () => delegate.generate(
      connection: connection,
      messages: messages,
      sampling: sampling,
    ),
  );

  @override
  ChatGeneration generateForPlugin({
    required PluginModelGenerationScope scope,
    required ModelConnection connection,
    required List<ChatMessage> messages,
    SamplingParameters sampling = const SamplingParameters(),
  }) => _accept(() {
    final port = delegate;
    if (port is! PluginModelGenerationPort) {
      throw StateError('Plugin generation is unavailable');
    }
    final pluginPort = port as PluginModelGenerationPort;
    return pluginPort.generateForPlugin(
      scope: scope,
      connection: connection,
      messages: messages,
      sampling: sampling,
    );
  });

  @override
  ChatGeneration generateDetailedForPlugin({
    required PluginModelGenerationScope scope,
    required ModelConnection connection,
    required List<ChatMessage> messages,
    required NyxGenerationOptions options,
    SamplingParameters sampling = const SamplingParameters(),
  }) => _accept(() {
    final port = delegate;
    if (port is! PluginDetailedModelGenerationPort) {
      throw StateError('Detailed plugin generation is unavailable');
    }
    return (port as PluginDetailedModelGenerationPort)
        .generateDetailedForPlugin(
          scope: scope,
          connection: connection,
          messages: messages,
          options: options,
          sampling: sampling,
        );
  });

  @override
  void pauseForBackup() {
    _paused = true;
    for (final operation in _active.toList(growable: false)) {
      operation.cancel();
    }
  }

  @override
  Future<void> drainForBackup() async {
    // HTTP cancel 已同步调用 record；对应持久化由同代账本的 drain 等待。
    if (_active.isNotEmpty) throw StateError('Generation did not stop');
  }

  @override
  Future<void> resumeAfterBackup() async {
    if (!_retired) _paused = false;
  }

  @override
  void retireAfterRestore() {
    _retired = true;
    pauseForBackup();
  }
}

final class _TrackedUsageGeneration implements ChatGeneration {
  _TrackedUsageGeneration(this.delegate, this.onFinished) {
    _events = StreamController<ChatGenerationEvent>(
      sync: true,
      onListen: _listen,
      onPause: () => _subscription?.pause(),
      onResume: () => _subscription?.resume(),
      onCancel: cancel,
    );
  }

  final ChatGeneration delegate;
  final void Function(_TrackedUsageGeneration) onFinished;
  late final StreamController<ChatGenerationEvent> _events;
  StreamSubscription<ChatGenerationEvent>? _subscription;
  bool _cancelled = false;

  void _listen() {
    if (_cancelled) return;
    _subscription = delegate.events.listen(
      (event) {
        if (!_cancelled) _events.add(event);
      },
      onError: (Object error, StackTrace stack) {
        if (!_cancelled) _events.addError(error, stack);
      },
      onDone: () {
        onFinished(this);
        unawaited(_events.close());
      },
    );
    if (_cancelled) unawaited(_subscription?.cancel());
  }

  @override
  Stream<ChatGenerationEvent> get events => _events.stream;

  @override
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    delegate.cancel();
    onFinished(this);
    unawaited(_subscription?.cancel());
    unawaited(_events.close());
  }
}
