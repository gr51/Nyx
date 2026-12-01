// 原生卡 L4 插件共用的会话运行时基类：配置加载、串行写入、事件订阅、变更通知与租约清理。
import 'dart:async';

import '../../../plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/plugins/domain/services/plugin_card_configs.dart';
import 'native_card_plugin_config.dart';

/// 每个会话租约一个实例；租约撤销后停止订阅且不再写入。
abstract base class NativeCardPluginRuntime<C extends Object> {
  NativeCardPluginRuntime(this.nyx);

  final NyxPluginHostContext nyx;
  final _changes = StreamController<void>.broadcast();
  final _subscriptions = <StreamSubscription<Object?>>[];
  Future<void> _tail = Future.value();
  bool _disposed = false;

  C? config;

  /// 卡片配置存在但无效时的原因，供面板提示卡片作者。
  String? configError;

  /// 最近一次需要用户处理的写入失败；成功后清除。
  String? failure;

  /// 清单声明的会话设置快照；启动及设置变更时刷新。
  Map<String, Object?> settings = const {};

  /// 卡片配置中的别名键，例如蓝图里的 `nyx.opening_selector`。
  String get configAlias;

  Stream<void> get changes => _changes.stream;
  bool get disposed => _disposed || !nyx.isCurrent;

  C parseConfig(Object raw);

  /// 配置加载或变化后调用；只读取状态，不写变量。
  Future<void> onConfigLoaded();

  /// 由展示层设置，注册或更新槽位贡献；领域层不接触 Flutter。
  void Function()? onRender;

  void render() {
    if (!disposed) onRender?.call();
  }

  Future<void> start() async {
    unawaited(nyx.revoked.then((_) => _dispose()));
    _subscriptions.add(
      nyx.settings.changes.listen((_) => background(_reloadSettings)),
    );
    _subscriptions.add(
      NativeCardPluginConfigs.instance.changes
          .where((id) => id == nyx.sessionId)
          .listen((_) => background(reload)),
    );
    await _readSettings();
    await reload();
  }

  Future<void> _readSettings() async {
    final values = await nyx.settings.read();
    if (!disposed) settings = values;
  }

  Future<void> _reloadSettings() async {
    await _readSettings();
    if (disposed) return;
    render();
    notify();
  }

  Future<void> reload() async {
    final raw = await readNativeCardPluginConfig(nyx, alias: configAlias);
    if (disposed) return;
    config = null;
    configError = null;
    if (raw != null) {
      try {
        config = parseConfig(raw);
      } on FormatException catch (error) {
        configError = error.message;
      }
    }
    await onConfigLoaded();
    if (disposed) return;
    render();
    notify();
  }

  void listen(String topic, Future<void> Function() handler) {
    _subscriptions.add(nyx.events.subscribe(topic).listen((_) => background(handler)));
  }

  /// 同一插件的写入按提交顺序执行，避免读改写交错。
  Future<T> serial<T>(Future<T> Function() work) {
    final next = _tail.then((_) {
      if (disposed) throw StateError('会话已切换');
      return work();
    });
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  void background(Future<void> Function() work) {
    unawaited(serial(work).catchError((Object _) {}));
  }

  /// 执行用户触发的写入；失败时记录 [failure] 并重新抛出，界面据此提示。
  Future<void> commit(Future<void> Function() work, {String message = '保存失败，请重试'}) async {
    try {
      await serial(work);
      failure = null;
    } catch (_) {
      if (!disposed) failure = message;
      rethrow;
    } finally {
      if (!disposed) {
        render();
        notify();
      }
    }
  }

  /// 在可变副本上修改 chat 变量。
  Future<void> updateChatVariables(void Function(Map<String, Object?> scope) update) =>
      nyx.variables.updateVariablesWith(NyxVariableScope.chat, (scope) {
        update(scope);
        return scope;
      });

  void notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  void _dispose() {
    _disposed = true;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    unawaited(_changes.close());
  }
}
