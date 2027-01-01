// 管理原生卡规则的内容摘要与会话授权，确认后仍校验原会话和设置代次。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/rules/data/mappers/rule_pack_codec.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';
import 'package:nyx/features/stories/domain/models/chat_plugin_grant.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/presentation/services/chat_session_contribution.dart';

final class NativeCardRuleAuthorization {
  const NativeCardRuleAuthorization(
    this.contribution, {
    required this.isCurrent,
  });

  final ChatSessionContributionContext contribution;
  final bool Function() isCurrent;

  Future<bool> authorize(ChatSession session, RulePack pack) async {
    final model = contribution.model;
    final token = model.captureSettings();
    if (!isCurrent() ||
        token == null ||
        !identical(model.currentSession, session)) {
      return false;
    }
    final digest = sha256
        .convert(utf8.encode(jsonEncode(RulePackCodec.toJson(pack))))
        .toString();
    final grant = ChatPluginGrant(
      id: 'nyx-card-rules',
      digest: digest,
      capabilities: const {'card.rules'},
    );
    if (session.pluginGrants.contains(grant)) {
      return model.isPluginGrantActive(token, grant);
    }
    final context = contribution.context();
    if (!context.mounted) return false;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('启用角色卡规则？'),
        content: const Text('此会话中的角色卡规则可修改会话变量并注入提示词。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('暂不启用'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('启用'),
          ),
        ],
      ),
    );
    if (approved != true ||
        !isCurrent() ||
        !identical(model.currentSession, session) ||
        !model.isSettingsCurrent(token)) {
      return false;
    }
    try {
      return await model.setPluginGrants(token, [
        ...session.pluginGrants.where((item) => item.id != grant.id),
        grant,
      ], nativeCardRuleAuthorization: true);
    } catch (_) {
      return false;
    }
  }
}
