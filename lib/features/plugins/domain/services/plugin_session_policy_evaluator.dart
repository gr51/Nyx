// 校验会话策略与调用租约，为单次插件生成申请签发宿主凭据。
import '../models/plugin_session_policy.dart';
import '../repositories/plugin_session_state_repository.dart';

enum PluginGenerationPolicyIssue { unavailable, stale, disabled, declined }

final class PluginGenerationPolicyException implements Exception {
  const PluginGenerationPolicyException(this.issue);

  final PluginGenerationPolicyIssue issue;

  @override
  String toString() => 'PluginGenerationPolicyException(${issue.name})';
}

/// 绑定精确的会话、插件和包摘要；一个逻辑生成只能绑定一次。
final class PluginGenerationAuthorization {
  PluginGenerationAuthorization._(this.scope, this._isCurrent);

  final PluginStateScope scope;
  final bool Function() _isCurrent;
  bool _bound = false;
  bool _closed = false;

  /// 宿主在生成准备、增量发布和返回结果前复核授权。
  bool get isCurrent => !_closed && _isCurrent();

  /// 固定到单个逻辑调用；该调用的各个 HTTP 路由候选共用授权。
  void bind() {
    const stale = PluginGenerationPolicyException(PluginGenerationPolicyIssue.stale);
    if (_bound) throw stale;
    _bound = true;
    if (!isCurrent) throw stale;
  }

  /// 宿主在请求终态或撤销时关闭授权；传输取消与配额结算仍由模型仓库完成。
  void close() => _closed = true;
}

final class PluginSessionPolicyEvaluator {
  const PluginSessionPolicyEvaluator();

  /// scope、策略读取与确认都由可信宿主提供。isCurrent 校验精确包授权、
  /// 会话代际及当前请求租约，调用结算后须返回 false。confirm 只确认宿主已冻结的本次输入。
  /// readPolicy 返回已发布的会话策略；加载中或不可用时返回 null。
  Future<PluginGenerationAuthorization> authorizeGeneration({
    required PluginStateScope scope,
    required PluginSessionPolicy? Function() readPolicy,
    required bool Function() isCurrent,
    required Future<bool> Function() confirm,
  }) async {
    const stale = PluginGenerationPolicyException(PluginGenerationPolicyIssue.stale);
    const unavailable = PluginGenerationPolicyException(
      PluginGenerationPolicyIssue.unavailable,
    );
    if (!_current(isCurrent)) throw stale;
    final policy = _read(readPolicy);
    if (policy == null || policy.sessionId != scope.sessionId) throw unavailable;
    bool current() =>
        _read(readPolicy)?.sameSnapshot(policy) == true &&
        _current(isCurrent);
    if (!current()) throw stale;

    switch (policy.generationMode) {
      case PluginGenerationMode.disabled:
        throw const PluginGenerationPolicyException(
          PluginGenerationPolicyIssue.disabled,
        );
      case PluginGenerationMode.confirmEachCall:
        final bool approved;
        try {
          approved = await confirm();
        } catch (_) {
          if (!current()) throw stale;
          throw unavailable;
        }
        if (!current()) throw stale;
        if (!approved) {
          throw const PluginGenerationPolicyException(
            PluginGenerationPolicyIssue.declined,
          );
        }
      case PluginGenerationMode.trusted:
        break;
    }
    return PluginGenerationAuthorization._(scope, current);
  }

  static bool _current(bool Function() check) {
    try {
      return check();
    } catch (_) {
      return false;
    }
  }

  static PluginSessionPolicy? _read(PluginSessionPolicy? Function() read) {
    try {
      return read();
    } catch (_) {
      return null;
    }
  }
}
