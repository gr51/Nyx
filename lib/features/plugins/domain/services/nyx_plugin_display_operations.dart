// 为显示投影补充只读正则格式化与指定楼层刷新端口，不修改消息原文。
part of 'nyx_plugin_sdk.dart';

abstract interface class NyxPluginDisplayOperationPorts {
  bool get displayFormattingAvailable;
  bool get displayRefreshAvailable;

  Future<String> formatDisplayedText(
    NyxPluginAccess access,
    String text, {
    required String source,
    required String destination,
    num? depth,
    String? characterName,
  });

  Future<Map<String, Object?>> refreshDisplayedMessage(
    NyxPluginAccess access,
    int messageIndex,
  );
}

extension NyxPluginDisplayOperations on NyxPluginDisplay {
  NyxPluginDisplayOperationPorts get _operations {
    final ports = _ports;
    if (ports is! NyxPluginDisplayOperationPorts) {
      throw UnsupportedError('宿主未提供显示格式化与刷新端口');
    }
    return ports as NyxPluginDisplayOperationPorts;
  }

  /// 返回正则与宏处理后的正文；会话宏含角色及人设文本，需要 chat.read 和 variables.read。
  Future<String> format(
    String text, {
    String source = 'ai_output',
    String destination = 'display',
    num? depth,
    String? characterName,
  }) async {
    _access.checkCurrent();
    if (!_permissions.contains('chat.read') ||
        !_permissions.contains('variables.read')) {
      throw const NyxPluginRpcException('permission_denied');
    }
    if (text.length > 1024 * 1024 ||
        !const {
          'user_input',
          'ai_output',
          'slash_command',
          'world_info',
          'reasoning',
        }.contains(source) ||
        !const {'display', 'prompt'}.contains(destination) ||
        depth != null && !depth.isFinite ||
        characterName != null &&
            (characterName.length > 512 ||
                RegExp(r'[\x00-\x1f\x7f]').hasMatch(characterName))) {
      throw ArgumentError('显示格式化参数无效');
    }
    return _access._call(() {
      final owner = _operations;
      if (!owner.displayFormattingAvailable) {
        throw UnsupportedError('当前会话显示格式化不可用');
      }
      return owner.formatDisplayedText(
        _access,
        text,
        source: source,
        destination: destination,
        depth: depth,
        characterName: characterName,
      );
    });
  }

  /// 重新计算并通知真实显示消费者；返回刷新后的楼层投影和 refreshed 标识。
  Future<Map<String, Object?>> refresh(int index) async {
    _access.checkCurrent();
    _requireActiveAccess(_access);
    if (index < 0 || index >= 4096) throw RangeError('messageIndex');
    return _access._call(() async {
      final owner = _operations;
      if (!owner.displayRefreshAvailable) {
        throw UnsupportedError('当前会话显示刷新不可用');
      }
      return _resourceMap(await owner.refreshDisplayedMessage(_access, index));
    });
  }
}
