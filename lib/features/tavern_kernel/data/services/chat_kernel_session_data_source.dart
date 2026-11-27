// 读取当前激活会话及真实资源仓储，不伪造消息镜像、变量提交、事件或全局 flush。
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_session_snapshot.dart';
import 'package:nyx/features/stories/domain/variables/variable_snapshot.dart';

import 'kernel_host_bridge.dart';
import 'kernel_protocol.dart';
import 'kernel_readonly_service.dart';
import 'kernel_resource_service.dart';
import 'kernel_session_data_source.dart';
import 'kernel_snapshot.dart';

final class ChatKernelSessionDataSource implements KernelSessionDataSource {
  ChatKernelSessionDataSource({
    required this.sessionId,
    required this.epoch,
    required this.currentSession,
    required bool Function() isCurrent,
    required ResourceCatalogRepository catalog,
    required CharacterRepository characters,
    required PersonaRepository personas,
    VariableSnapshot? Function(String chatId)? variableSnapshot,
  }) : _isCurrent = isCurrent {
    resources = KernelResourceService(
      catalog: catalog, characters: characters, personas: personas,
      currentSession: currentSession,
      isCurrent: () => this.isCurrent(sessionId, epoch),
    );
    // 宏与资源必须共享同一个会话校验器，不能各自捕获不同的激活状态。
    readonly = KernelReadonlyService(
      resources: resources,
      variableSnapshot: variableSnapshot,
    );
  }

  static const features = <String>{
    'state.v1', 'resources.read.v1', 'macros.read.v1',
    'slash.read.v1', 'helper.version.v1',
  };

  final String sessionId;
  final int epoch;
  final ChatSessionSnapshot? Function() currentSession;
  final bool Function() _isCurrent;
  late final KernelResourceService resources;
  late final KernelReadonlyService readonly;

  @override
  Set<String> get supportedFeatures => features;
  @override
  Set<String> get supportedMethods => const {
    'session.state', ...KernelResourceService.methods,
    'macro.substitute', 'slash.trigger', 'helper.version',
  };

  @override
  bool isCurrent(String sessionId, int epoch) => this.sessionId == sessionId &&
      this.epoch == epoch && _isCurrent();

  void _check(String sessionId, int epoch, KernelWriteLease lease) {
    lease.check();
    if (!isCurrent(sessionId, epoch) || currentSession()?.id != sessionId) {
      KernelProtocol.fail(KernelError.stale);
    }
  }

  @override
  Future<Map<String, Object?>> dispatchRead(
    String sessionId,
    int epoch,
    String method,
    Map<String, Object?> params, {
    required KernelWriteLease lease,
  }) async {
    _check(sessionId, epoch, lease);
    final Map<String, Object?> result;
    if (method == 'session.state') {
      KernelProtocol.keys(params, const {});
      final session = resources.checkedSession(lease);
      result = {
        'sessionId': session.id, 'revision': session.revision,
        'updatedAt': session.updatedAt.toIso8601String(),
      };
    } else if (KernelResourceService.methods.contains(method)) {
      result = await resources.dispatch(method, params, lease: lease);
    } else if (KernelReadonlyService.methodFeatures.containsKey(method)) {
      result = await readonly.dispatch(method, params, lease: lease);
    } else {
      KernelProtocol.fail(KernelError.unavailable);
    }
    _check(sessionId, epoch, lease);
    return KernelProtocol.object(result);
  }

  @override
  Future<KernelSnapshot> snapshot(String sessionId, int epoch, {
    required KernelWriteLease lease,
  }) async {
    _check(sessionId, epoch, lease);
    KernelProtocol.fail(KernelError.unavailable);
  }

  @override
  Future<KernelSnapshot> replaceVariables(String sessionId, int epoch, {
    required int expectedRevision,
    required String opId,
    required KernelVariableTarget target,
    required Map<String, Object?> variables,
    required KernelWriteLease lease,
  }) async {
    _check(sessionId, epoch, lease);
    KernelProtocol.fail(KernelError.unavailable);
  }

  @override
  Future<void> flush(String sessionId, int epoch, {
    required KernelWriteLease lease,
  }) async {
    _check(sessionId, epoch, lease);
    KernelProtocol.fail(KernelError.unavailable);
  }

  @override
  Future<void> emit(String sessionId, int epoch, String event, List<Object?> args, {
    required bool awaitListeners,
    required KernelWriteLease lease,
  }) async {
    _check(sessionId, epoch, lease);
    KernelProtocol.fail(KernelError.unavailable);
  }
}
