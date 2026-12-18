// 定义应用注入的会话功能装配边界，让聊天页仅协调注册、授权和展示生命周期。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';

import '../../domain/models/chat_session.dart';
import '../view_models/chat_view_model.dart';
import 'package:nyx/features/stories/presentation/plugin_host/chat_native_plugin_host.dart';

/// 应用组合根选择实现；每个聊天模型只创建一个功能所有者。
typedef ChatSessionContributionFactory = ChatSessionContribution Function(
  ChatSessionContributionContext context,
);

/// 仓库和有效性按调用时读取，避免父级重建或切会话后继续持有旧依赖。
final class ChatSessionContributionContext {
  const ChatSessionContributionContext({
    required this.model,
    required this.characters,
    required this.context,
    required this.isCurrent,
  });

  final ChatViewModel model;
  final CharacterRepository? Function() characters;
  final BuildContext Function() context;
  final bool Function() isCurrent;
}

/// 这是应用装配接口；插件运行、脚本和权限仍复用公开 SDK 及现有会话宿主。
/// synchronize 同步撤销旧会话投影，异步结果通过 Listenable 通知；不得在同步阶段通知。
abstract class ChatSessionContribution extends ChangeNotifier {
  void synchronize();

  /// 应用合并注册对象时按 release manifest 的实际 ID 处理冲突。
  List<ChatNativePluginRegistration> get registrations => const [];

  Future<RulePack?> readRules(ChatSession session) async => null;

  Future<NyxCardPreferences?> readPreferences(ChatSession session) async =>
      null;

  Future<bool> authorizeRules(ChatSession session, RulePack pack) async =>
      false;

  int get diagnosticCount => 0;

  void showDiagnostics(BuildContext context) {}

  Widget? buildComposer(BuildContext context, ChatNativePluginHost host) =>
      null;

  Widget wrapConversation(BuildContext context, Widget child) => child;
}
