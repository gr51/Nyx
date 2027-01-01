// 展示回复生成失败与恢复操作，不承担聊天存储重试。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';
import 'package:nyx/domain/models/chat_failure.dart';

String chatGenerationFailureMessage(
  ChatFailureKind? failure, {
  BuildContext? context,
}) {
  String t(String zh, String en) =>
      context == null ? zh : NyxStrings.tr(context, zh, en);
  return switch (failure) {
    null => t(
      '已停止生成。可以重试原消息，或修改输入后发送。',
      'Generation stopped. Retry the message or edit your input.',
    ),
    ChatFailureKind.notConfigured => t(
      '尚未选择模型。打开模型配置选择模型或路由。',
      'No model selected. Open Model settings to choose a model or route.',
    ),
    ChatFailureKind.resourcesUnavailable => t(
      '资源无法读取或已删除。检查右栏资源选择后重新发送。',
      'Resources unavailable or deleted. Check session resources and resend.',
    ),
    ChatFailureKind.resourcesChanged => t(
      '原消息使用的资源已修改。可按当前设置新发。',
      'Resources changed since this message. Send again with current settings.',
    ),
    ChatFailureKind.resourceProcessing => t(
      '资源规则无效或内容过长。精简资源或关闭相关选择后重新发送。',
      'Invalid resource rules or content too long. Trim resources and resend.',
    ),
    ChatFailureKind.personaUnavailable => t(
      '人设无法读取。到工坊检查人设后重试。',
      'Could not load persona. Check Personas in Workshop and try again.',
    ),
    ChatFailureKind.connectionLoad => t(
      '无法读取模型配置。重新打开后重试。',
      'Could not load model settings. Reopen and try again.',
    ),
    ChatFailureKind.invalidConnection => t(
      '模型连接无效。检查接口地址、密钥和模型 ID。',
      'Invalid model connection. Check URL, API key, and model ID.',
    ),
    ChatFailureKind.authentication => t(
      '认证失败。检查 API Key 和模型权限后重试。',
      'Authentication failed. Check your API key and permissions.',
    ),
    ChatFailureKind.endpointNotFound => t(
      '未找到对话接口或模型。检查接口地址和模型 ID。',
      'Endpoint or model not found. Check URL and model ID.',
    ),
    ChatFailureKind.rateLimited => t(
      '请求过于频繁或额度不足。稍后重试，或检查服务额度。',
      'Rate limited or quota exceeded. Try again later or check quota.',
    ),
    ChatFailureKind.redirect => t(
      '接口要求跳转，已停止请求。核对模型配置中的接口地址。',
      'Endpoint redirected; request stopped. Verify the URL in Model settings.',
    ),
    ChatFailureKind.timeout => t(
      '回复超时。检查网络后重试。',
      'Response timed out. Check your connection and retry.',
    ),
    ChatFailureKind.interrupted => t(
      '连接中断，回复未完成。可以重试。',
      'Connection interrupted before completion. You can retry.',
    ),
    ChatFailureKind.emptyResponse => t(
      '模型没有返回文字。重试或更换模型。',
      'Model returned no text. Retry or switch models.',
    ),
    ChatFailureKind.unsupportedResponse => t(
      '模型返回了暂不支持的内容。选择支持文字对话的模型。',
      'Unsupported model response. Choose a text chat model.',
    ),
    ChatFailureKind.invalidResponse => t(
      '接口返回格式不兼容。检查接口地址或更换模型。',
      'Incompatible response format. Check the endpoint or switch models.',
    ),
    ChatFailureKind.imageTooLarge => t('图片过大', 'Image is too large'),
    ChatFailureKind.imageUnavailable => t(
      '图片附件已丢失或损坏，无法发送给模型。',
      'Image attachment is missing or corrupted and cannot be sent.',
    ),
    ChatFailureKind.requestTooLarge => t(
      '角色资料或对话过长。请缩短输入、精简角色资料，或新建对话。',
      'Character data or chat is too long. Shorten input or start a new chat.',
    ),
    ChatFailureKind.responseTooLarge => t(
      '回复超过大小限制。修改输入，要求简短回复后发送。',
      'Reply exceeded size limit. Ask for a shorter reply and resend.',
    ),
    ChatFailureKind.length => t(
      '回复达到长度上限。修改输入，要求简短回复后发送。',
      'Reply reached length limit. Ask for a shorter reply and resend.',
    ),
    ChatFailureKind.contentFilter => t(
      '服务停止了这次回复。调整输入后发送。',
      'Reply blocked by content filter. Adjust your input and resend.',
    ),
    ChatFailureKind.request => t(
      '无法连接模型服务。检查网络与接口后重试。',
      'Could not connect to model service. Check network and endpoint.',
    ),
  };
}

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
    final s = NyxStrings.of(context);
    final message = chatGenerationFailureMessage(failure, context: context);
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
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
      child: NyxStatusBanner(
        message: message,
        tone: isError ? NyxStatusTone.error : NyxStatusTone.info,
        icon: isError
            ? Icons.error_outline_rounded
            : Icons.pause_circle_outline_rounded,
        compact: true,
        onDismiss: onDismiss,
        actions: [
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: actionStyle,
              child: Text(s.text('重试原消息', 'Retry')),
            ),
          if (onNewResourceSend != null &&
              (failure == ChatFailureKind.resourcesUnavailable ||
                  failure == ChatFailureKind.resourcesChanged ||
                  failure == ChatFailureKind.resourceProcessing))
            TextButton(
              onPressed: onNewResourceSend,
              style: actionStyle,
              child: Text(s.text('按当前设置新发', 'Send with current settings')),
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
              child: Text(s.text('配置模型', 'Model settings')),
            ),
        ],
      ),
    );
  }
}
