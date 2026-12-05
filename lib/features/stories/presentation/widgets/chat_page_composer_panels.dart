// 组装输入区上方的群聊发言者条、脚本按钮栏、附件草稿作用域与插件面板。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/stories/domain/repositories/chat_image_repository.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../services/chat_native_plugin_host.dart';
import '../services/chat_card_surface_runtime.dart';
import 'chat_group_speaker_bar.dart';
import 'chat_image_strip.dart';
import 'chat_plugin_panels.dart';
import 'chat_script_buttons_bar.dart';

/// 输入区上方会话级面板；群聊发言者与插件面板按原条件出现，脚本按钮始终最先。
class ChatPageComposerPanels extends StatelessWidget {
  const ChatPageComposerPanels({
    super.key,
    required this.model,
    required this.ready,
    required this.canChangeModel,
    required this.pluginPackageRepository,
    required this.pluginStateRepository,
    this.nativePluginHost,
    this.nativeCardScript,
    required this.draft,
    required this.cardSessionPort,
    required this.onOpenGroupSettings,
    required this.onOpenPluginSettings,
  });

  final ChatViewModel? model;
  final bool ready;
  final bool canChangeModel;
  final PluginPackageRepository? pluginPackageRepository;
  final PluginSessionStateRepository? pluginStateRepository;
  final ChatNativePluginHost? nativePluginHost;
  final Widget? nativeCardScript;
  final TextEditingController draft;
  final ChatCardSessionPort? Function() cardSessionPort;
  final VoidCallback onOpenGroupSettings;
  final VoidCallback onOpenPluginSettings;

  @override
  Widget build(BuildContext context) {
    final model = this.model;
    final group = model?.currentSession?.group;
    final speakerBar = group == null || model == null
        ? null
        : ChatGroupSpeakerBar(
            group: group,
            speaker: model.currentSession!.groupSpeaker,
            enabled: ready && canChangeModel && !model.busy,
            onSelect: (id) => unawaited(model.selectGroupSpeaker(id)),
            onOpenSettings: onOpenGroupSettings,
          );
    final panels =
        model != null &&
            ready &&
            pluginPackageRepository != null &&
            pluginStateRepository != null
        ? ChatPluginPanels(
            model: model,
            packages: pluginPackageRepository!,
            states: pluginStateRepository!,
            nativeHost: nativePluginHost,
            draft: draft,
            onOpenSettings: onOpenPluginSettings,
          )
        : null;
    final panel = speakerBar == null
        ? panels
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [speakerBar, ?panels],
          );
    final bar = ChatScriptButtonsBar(chat: model, port: cardSessionPort);
    if (panel == null && nativeCardScript == null) return bar;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [bar, ?nativeCardScript, ?panel],
    );
  }
}

/// 把当前会话的附件草稿投影给输入区与消息列表读取。
class ChatPageComposerAttachmentScope extends StatelessWidget {
  const ChatPageComposerAttachmentScope({
    super.key,
    required this.model,
    required this.repository,
    required this.child,
  });

  final ChatViewModel? model;
  final ChatImageRepository repository;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ChatImageDraftScope(
      images: model?.draftImages ?? const [],
      onRemove: model?.canSend == true ? model!.removeDraftImage : null,
      repository: repository,
      child: child,
    );
  }
}
