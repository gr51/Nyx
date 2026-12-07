// 定义通用会话快照、原子提交和独立变量所有者端口，并校验每次请求的清单权限与租约。
part of 'nyx_plugin_sdk.dart';

abstract interface class NyxPluginConversationPorts {
  Future<Map<String, Object?>> readConversation(NyxPluginAccess access);

  /// 所有者在同一持久化事务中校验修订、操作身份及发布租约，再发布完整消息流。
  Future<Map<String, Object?>> commitConversation(
    NyxPluginAccess access, {
    required int expectedRevision,
    required String operationId,
    required Map<String, Object?> change,
  });
}

/// 为依赖会话选择的文档提交提供同步修订检查，所有者在实际发布点重验。
abstract interface class NyxPluginConversationRevisionPorts {
  int readConversationRevision(NyxPluginAccess access);
}

/// 可选的隔离变量所有者；键只允许 `preset`、`script:<id>` 和 `extension:<id>`。
/// 缺少的键表示该 owner 不提供此作用域，不能借用 chat 表或临时空表。
abstract interface class NyxPluginConversationScopePorts {
  Future<Map<String, NyxPluginConversationScopeSnapshot>>
  readConversationScopes(NyxPluginAccess access);

  /// owner 必须将 values、修订和操作回执原子持久化，在真实发布点调用
  /// checkCurrent，并按插件 ID、包摘要及 operationId 拒绝不同 payload 重放。
  /// 真实发布并同步内存后调用 onCommitted；若同时修改会话，传回实际会话修订，
  /// 以便提交后仍锁定该修订。独立 owner 不传 sessionRevision，重放也须确认回执。
  Future<void> commitConversationScope(
    NyxPluginAccess access, {
    required String scope,
    required String? scopeId,
    required int expectedRevision,
    required String operationId,
    required String requestDigest,
    required Map<String, Object?> values,
    required void Function() checkCurrent,
    required void Function({int? sessionRevision}) onCommitted,
  });
}

final class NyxPluginConversationScopeSnapshot {
  NyxPluginConversationScopeSnapshot({
    required this.revision,
    required Map<String, Object?> values,
  }) : values = VariableValues(values).entries {
    if (revision < 0 || revision > 9007199254740991) {
      throw ArgumentError.value(revision, 'revision');
    }
  }

  final int revision;
  final Map<String, Object?> values;
}

abstract interface class NyxPluginConversationHistoryPorts {
  Future<Map<String, Object?>> readConversationHistory(
    NyxPluginAccess access,
    String id,
  );
}

extension NyxPluginConversationApi on NyxPluginHostContext {
  void _requireConversationPermission(String permission) {
    _access._check();
    if (!release.manifest.contributions.permissions.contains(permission)) {
      throw const NyxPluginRpcException('permission_denied');
    }
  }

  NyxPluginConversationPorts get _conversationOwner =>
      _ports is NyxPluginConversationPorts
      ? _ports as NyxPluginConversationPorts
      : throw UnsupportedError('宿主未提供会话文档端口');

  Future<Map<String, Object?>> readConversation() {
    _requireConversationPermission('chat.read');
    _requireConversationPermission('variables.read');
    return _access._call(
      () async =>
          _resourceMap(await _conversationOwner.readConversation(_access)),
    );
  }

  Future<Map<String, Object?>> commitConversation({
    required int expectedRevision,
    required String operationId,
    required Map<String, Object?> change,
  }) {
    _requireConversationPermission('chat.read');
    _requireConversationPermission('variables.read');
    _requireActiveAccess(_access);
    if (expectedRevision < 0 ||
        expectedRevision >= 9007199254740991 ||
        operationId.isEmpty ||
        operationId.length > 128 ||
        operationId.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw ArgumentError('会话提交身份或修订无效');
    }
    final frozen = _resourceMap(change);
    final type = frozen['type'];
    if (type == 'variables.replace') {
      _requireConversationPermission('variables.write');
    } else if (const {
      'messages.patch',
      'messages.create',
      'messages.delete',
      'messages.rotate',
      'settings.worldbook',
    }.contains(type)) {
      _requireConversationPermission('chat.write');
      if (_conversationChangesVariables(frozen)) {
        _requireConversationPermission('variables.write');
      }
    } else {
      throw ArgumentError('不支持的会话变更');
    }
    return _access._call(
      () async => _resourceMap(
        await _conversationOwner.commitConversation(
          _access,
          expectedRevision: expectedRevision,
          operationId: operationId,
          change: frozen,
        ),
      ),
    );
  }

  Future<Map<String, Object?>> readConversationHistory(String id) {
    _requireConversationPermission('chat.read');
    _requireConversationPermission('variables.read');
    if (id.isEmpty || id.length > 256) throw ArgumentError('历史身份无效');
    final owner = _ports;
    if (owner is! NyxPluginConversationHistoryPorts) {
      throw UnsupportedError('宿主未提供历史会话读取端口');
    }
    return _access._call(
      () async => _resourceMap(
        await (owner as NyxPluginConversationHistoryPorts)
            .readConversationHistory(_access, id),
      ),
    );
  }
}

bool _conversationChangesVariables(Map<String, Object?> change) {
  final rows =
      change[change['type'] == 'messages.create' ? 'messages' : 'patches'];
  return rows is List &&
      rows.any(
        (row) =>
            row is Map &&
            (row.containsKey('data') || row.containsKey('variables')),
      );
}
