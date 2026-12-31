// 将可信插件会话身份随单次生成尝试显式传给支持配额的仓库。
import 'package:nyx/domain/models/chat_failure.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/plugins/domain/models/nyx_generation_options.dart';
import 'package:nyx/features/plugins/domain/services/plugin_generation_quota.dart';
import 'package:nyx/features/plugins/domain/services/plugin_session_policy_evaluator.dart';

import '../models/chat_message.dart';
import 'chat_generation_repository.dart';

/// 由可信宿主构造；会话内所有插件共用额度，插件身份随该请求冻结。
final class PluginModelGenerationScope {
  /// 旧宿主构造路径无可信策略快照，保留签名以兼容编译但生成时拒绝。
  @Deprecated(
    'Use PluginModelGenerationScope.authorized with a host-issued authorization',
  )
  PluginModelGenerationScope({
    required this.sessionId,
    required this.pluginId,
    PluginGenerationQuota? quota,
  }) : digest = null,
       _authorization = null,
       _quota = quota ?? _sharedQuota {
    if (sessionId.trim().isEmpty || pluginId.trim().isEmpty) {
      throw ArgumentError('插件生成缺少会话或插件身份');
    }
  }

  /// 一个逻辑请求创建一次；有序路由的每个 HTTP 尝试都在同一会话额度中结算。
  PluginModelGenerationScope.authorized(
    PluginGenerationAuthorization authorization,
  ) : sessionId = authorization.scope.sessionId,
      pluginId = authorization.scope.pluginId,
      digest = authorization.scope.digest,
      _authorization = authorization,
      _quota = _sharedQuota {
    authorization.bind();
  }

  static final _sharedQuota = PluginGenerationQuota();

  final String sessionId;
  final String pluginId;
  final String? digest;
  final PluginGenerationAuthorization? _authorization;
  final PluginGenerationQuota _quota;

  PluginGenerationQuotaSnapshot get quotaStatus => _quota.snapshot(sessionId);

  void _requireCurrent() {
    if (_authorization == null || !_authorization.isCurrent) {
      throw const ChatFailure(ChatFailureKind.interrupted);
    }
  }

  /// HTTP 仓库在启动每次尝试时调用；已撤销的请求不会占用额度。
  PluginGenerationQuotaLease acquire() {
    _requireCurrent();
    return _quota.acquire(sessionId: sessionId);
  }
}

/// 支持插件请求配额与真实服务商用量结算的生成端口。
abstract interface class PluginModelGenerationPort {
  ChatGeneration generateForPlugin({
    required PluginModelGenerationScope scope,
    required ModelConnection connection,
    required List<ChatMessage> messages,
    SamplingParameters sampling = const SamplingParameters(),
  });
}

/// 在插件入口绑定 scope，复用现有路由及其取消语义。
abstract interface class PluginDetailedModelGenerationPort {
  ChatGeneration generateDetailedForPlugin({
    required PluginModelGenerationScope scope,
    required ModelConnection connection,
    required List<ChatMessage> messages,
    required NyxGenerationOptions options,
    SamplingParameters sampling = const SamplingParameters(),
  });
}

final class PluginScopedGenerationRepository
    implements ChatGenerationRepository {
  const PluginScopedGenerationRepository({
    required this._delegate,
    required this._scope,
  });

  ChatGeneration generateDetailed({
    required ModelConnection connection,
    required List<ChatMessage> messages,
    required NyxGenerationOptions options,
    SamplingParameters sampling = const SamplingParameters(),
  }) {
    _scope._requireCurrent();
    final port = _delegate;
    if (port is! PluginDetailedModelGenerationPort) {
      throw const ChatFailure(ChatFailureKind.unsupportedResponse);
    }
    return (port as PluginDetailedModelGenerationPort)
        .generateDetailedForPlugin(
          scope: _scope,
          connection: connection,
          messages: messages,
          options: options,
          sampling: sampling,
        );
  }

  final ChatGenerationRepository _delegate;
  final PluginModelGenerationScope _scope;

  @override
  ChatGeneration generate({
    required ModelConnection connection,
    required List<ChatMessage> messages,
    SamplingParameters sampling = const SamplingParameters(),
  }) {
    _scope._requireCurrent();
    if (_delegate case final PluginModelGenerationPort port) {
      return port.generateForPlugin(
        scope: _scope,
        connection: connection,
        messages: messages,
        sampling: sampling,
      );
    }
    // 未实现配额端口的仓库不能将插件请求降级为普通聊天。
    throw const ChatFailure(ChatFailureKind.request);
  }
}
