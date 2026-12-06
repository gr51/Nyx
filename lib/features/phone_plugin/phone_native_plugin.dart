// 小手机原生插件：声明清单与设置，按会话装配状态并注册会话层、回复处理、提示处理与卡运行时四个扩展点。
import 'dart:async';

import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

import 'data/repositories/plugin_phone_state_repository.dart';
import 'domain/services/phone_card_runtime.dart';
import 'domain/services/phone_config_codec.dart';
import 'domain/services/phone_prompt_processor.dart';
import 'domain/services/phone_reply_processor.dart';
import 'domain/services/phone_session.dart';
import 'presentation/widgets/phone_session_layers.dart';

abstract final class PhoneNativePlugin {
  /// 清单 ID 受 `^[a-z][a-z0-9_-]{0,63}$` 约束；卡片协议名使用 `nyx.phone`。
  static const id = 'nyx-phone';
  static const protocol = PhoneCardRuntime.protocol;
  static const autoInjectSetting = 'autoInject';
  static const contextSetting = 'contextMessages';

  static PluginManifestV2 manifest() => PluginManifestV2(
    id: id,
    name: '小手机',
    version: '1.0.0',
    minAppVersion: '1.0.0',
    contributions: PluginContributionManifest(
      slots: {PluginSlotId.pluginSettings},
      permissions: {
        'chat.read',
        'variables.read',
        'storage.local',
        'events.subscribe',
        'ui.render',
      },
      settingsSchema: [
        PluginSettingField(
          key: autoInjectSetting,
          label: '手机内容注入提示词',
          type: PluginSettingFieldType.toggle,
          defaultValue: true,
        ),
        PluginSettingField(
          key: contextSetting,
          label: '注入的手机消息条数',
          type: PluginSettingFieldType.number,
          defaultValue: 6,
          min: 0,
          max: 20,
        ),
      ],
    ),
  );

  static Future<void> start(
    NyxPluginRelease release,
    NyxPluginHostContext nyx,
  ) async {
    final session = PhoneSession(
      repository: PluginPhoneStateRepository(nyx.storage),
      readVariables: () => nyx.variables.readScope(NyxVariableScope.chat),
    );
    Future<void> reloadConfig() async {
      final chat = await _scope(nyx, NyxVariableScope.chat);
      final character = await _scope(nyx, NyxVariableScope.character);
      if (session.disposed) return;
      await session.load(PhoneConfigCodec.resolve(chat, character));
    }

    Future<void> reloadSettings() async {
      final values = await nyx.settings.read();
      session.updateSettings(
        autoInject: values[autoInjectSetting] != false,
        contextMessages: (values[contextSetting] as num?)?.toInt() ?? 6,
      );
    }

    nyx.ui.register(
      PluginSlotContribution(
        contributionId: 'settings',
        pluginId: nyx.pluginId,
        slot: PluginSlotId.pluginSettings,
        label: '小手机设置',
        iconName: 'settings',
      ),
    );

    final ext = nyx.extensions;
    ext.registerSessionLayer(
      PhoneSessionLayer(session, NyxSessionLayerKind.floating),
    );
    ext.registerSessionLayer(
      PhoneSessionLayer(session, NyxSessionLayerKind.fullscreen),
    );
    ext.registerReplyProcessor(PhoneReplyProcessor(session));
    ext.registerPromptProcessor(PhonePromptProcessor(session));
    ext.registerCardRuntime(
      PhoneCardRuntime(pluginId: nyx.pluginId, onAttach: (_) => reloadConfig()),
    );

    void quietly(Future<void> Function() work) =>
        unawaited(Future(work).catchError((Object _) {}));

    final subscriptions = <StreamSubscription<Object?>>[
      // 本轮请求已装配手机片段，用户发出的手机内容记为已同步。
      nyx.events
          .subscribe('chat.message.accepted')
          .listen((_) => quietly(session.markSynced)),
      // 回复可能改写好感等绑定变量，刷新联系人页展示值。
      nyx.events
          .subscribe('chat.reply.completed')
          .listen((_) => quietly(session.refreshVariables)),
      nyx.settings.changes.listen((_) => quietly(reloadSettings)),
    ];
    unawaited(
      nyx.revoked.then((_) async {
        session.dispose();
        for (final subscription in subscriptions) {
          await subscription.cancel();
        }
      }),
    );

    // 启动只读取状态与配置，不写私有状态、不注入提示。
    await reloadSettings();
    await reloadConfig();
  }

  static Future<Map<String, Object?>> _scope(
    NyxPluginHostContext nyx,
    NyxVariableScope scope,
  ) async {
    try {
      return await nyx.variables.readScope(scope);
    } on Object {
      return const {};
    }
  }
}
