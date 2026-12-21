// 持久化与读取当前会话原生卡脚本的暂停开关状态，读失败按未暂停处理。
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';

final class ChatCardScriptPauseStore {
  const ChatCardScriptPauseStore({
    required this.sessionId,
    required this.states,
    required this.isCurrent,
  });

  static const _cardScriptPausedKey = 'nyx.card_script.paused';

  final String sessionId;
  final PluginSessionStateRepository states;
  final bool Function() isCurrent;

  Future<bool> readPaused({
    required String pluginId,
    required String digest,
  }) async {
    if (!isCurrent()) return false;
    try {
      final scope = PluginStateScope(
        sessionId: sessionId,
        pluginId: pluginId,
        digest: digest,
      );
      return await states.get(scope, _cardScriptPausedKey) == '1';
    } on Object {
      return false;
    }
  }

  Future<void> writePaused({
    required String pluginId,
    required String digest,
    required bool paused,
  }) async {
    if (!isCurrent()) return;
    try {
      final scope = PluginStateScope(
        sessionId: sessionId,
        pluginId: pluginId,
        digest: digest,
      );
      if (paused) {
        await states.set(
          scope,
          _cardScriptPausedKey,
          '1',
          isCurrent: isCurrent,
        );
      } else {
        await states.delete(
          scope,
          _cardScriptPausedKey,
          isCurrent: isCurrent,
        );
      }
    } on Object {
      // 持久化失败不影响当前会话内的即时开关状态。
    }
  }
}
