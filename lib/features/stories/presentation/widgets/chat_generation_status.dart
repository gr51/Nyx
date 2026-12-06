// 展示回复生成失败与恢复操作，不承担聊天存储重试。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';

import '../../domain/models/chat_failure.dart';

String chatGenerationFailureMessage(ChatFailureKind? failure) => switch (failure) {
  null => '已停止生成。可以重试原消息，或修改输入后发送。',
  ChatFailureKind.notConfigured => '尚未选择模型。打开模型配置选择模型或路由。',
  ChatFailureKind.resourcesUnavailable => '资源无法读取或已删除。检查右栏资源选择后重新发送。',
  ChatFailureKind.resourcesChanged => '原消息使用的资源已修改。可按当前设置新发。',
  ChatFailureKind.resourceProcessing => '资源规则无效或内容过长。精简资源或关闭相关选择后重新发送。',
  ChatFailureKind.personaUnavailable => '人设无法读取。到工坊检查人设后重试。',
  ChatFailureKind.connectionLoad => '无法读取模型配置。重新打开后重试。',
  ChatFailureKind.invalidConnection => '模型连接无效。检查接口地址、密钥和模型 ID。',
  ChatFailureKind.authentication => '认证失败。检查 API Key 和模型权限后重试。',
  ChatFailureKind.endpointNotFound => '未找到对话接口或模型。检查接口地址和模型 ID。',
  ChatFailureKind.rateLimited => '请求过于频繁或额度不足。稍后重试，或检查服务额度。',
  ChatFailureKind.redirect => '接口要求跳转，已停止请求。核对模型配置中的接口地址。',
  ChatFailureKind.timeout => '回复超时。检查网络后重试。',
  ChatFailureKind.interrupted => '连接中断，回复未完成。可以重试。',
  ChatFailureKind.emptyResponse => '模型没有返回文字。重试或更换模型。',
  ChatFailureKind.unsupportedResponse => '模型返回了暂不支持的内容。选择支持文字对话的模型。',
  ChatFailureKind.invalidResponse => '接口返回格式不兼容。检查接口地址或更换模型。',
  ChatFailureKind.imageTooLarge => '图片过大',
  ChatFailureKind.requestTooLarge => '角色资料或对话过长。请缩短输入、精简角色资料，或新建对话。',
  ChatFailureKind.responseTooLarge => '回复超过大小限制。修改输入，要求简短回复后发送。',
  ChatFailureKind.length => '回复达到长度上限。修改输入，要求简短回复后发送。',
  ChatFailureKind.contentFilter => '服务停止了这次回复。调整输入后发送。',
  ChatFailureKind.request => '无法连接模型服务。检查网络与接口后重试。',
};

class ChatGenerationStatus extends StatelessWidget {
  const ChatGenerationStatus({
    super.key,
    required this.failure,
    required this.onConfigure,
    this.onRetry,
    this.onNewResourceSend,
    this.onDismiss,
  });

  final ChatFailureKind? failure;
  final VoidCallback onConfigure;
  final VoidCallback? onRetry;
  final VoidCallback? onNewResourceSend;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final message = chatGenerationFailureMessage(failure);
    final configure = switch (failure) {
      ChatFailureKind.notConfigured ||
      ChatFailureKind.connectionLoad ||
      ChatFailureKind.invalidConnection ||
      ChatFailureKind.authentication ||
      ChatFailureKind.endpointNotFound ||
      ChatFailureKind.redirect ||
      ChatFailureKind.unsupportedResponse ||
      ChatFailureKind.invalidResponse ||
      ChatFailureKind.emptyResponse => true,
      _ => false,
    };
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final isError = failure != null;
    final actionStyle = nyxBannerActionStyle(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
      child: NyxStatusBanner(
        message: message,
        tone: isError ? NyxStatusTone.error : NyxStatusTone.info,
        icon: isError
            ? Icons.error_outline_rounded
            : Icons.pause_circle_outline_rounded,
        onDismiss: onDismiss,
        actions: [
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: actionStyle,
              child: const Text('重试原消息'),
            ),
          if (onNewResourceSend != null &&
              (failure == ChatFailureKind.resourcesUnavailable ||
                  failure == ChatFailureKind.resourcesChanged ||
                  failure == ChatFailureKind.resourceProcessing))
            TextButton(
              onPressed: onNewResourceSend,
              style: actionStyle,
              child: const Text('按当前设置新发'),
            ),
          if (configure)
            TextButton(
              onPressed: onConfigure,
              style: TextButton.styleFrom(
                foregroundColor: nyx.muted,
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
                textStyle: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
              child: const Text('配置模型'),
            ),
        ],
      ),
    );
  }
}
