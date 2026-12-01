// 卡运行时扩展点：角色卡以 requires:nyx-phone 或 nyx.phone 协议声明小手机时接管，重新读取卡片配置。
import 'dart:async';

import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';

final class PhoneCardRuntime implements NyxCardRuntime {
  PhoneCardRuntime({required this.pluginId, required this.onAttach});

  static const protocol = 'nyx.phone';

  @override
  final String pluginId;

  final FutureOr<void> Function(String cardId) onAttach;

  /// 最近一次接管的角色卡 ID。
  String? attachedCardId;

  @override
  Set<String> get protocols => const {protocol};

  @override
  Future<void> attach(NyxCardRuntimeRequest request) async {
    attachedCardId = request.cardId;
    await onAttach(request.cardId);
  }
}
