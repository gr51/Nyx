// 展示回复生成失败与恢复操作，不承担聊天存储重试。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

import '../../domain/models/chat_failure.dart';

class ChatGenerationStatus extends StatelessWidget {
  const ChatGenerationStatus({
    super.key,
    required this.failure,
    required this.onConfigure,
    this.onRetry,
    this.onNewResourceSend,
  });

  final ChatFailureKind? failure;
  final VoidCallback onConfigure;
  final VoidCallback? onRetry;
  final VoidCallback? onNewResourceSend;

  @override
  Widget build(BuildContext context) {
    final message = switch (failure) {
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
    final accent = isError ? theme.colorScheme.error : nyx.accent;
    final isDark = nyx.brightness == Brightness.dark;
    final hasActions =
        onRetry != null ||
        (onNewResourceSend != null &&
            (failure == ChatFailureKind.resourcesUnavailable ||
                failure == ChatFailureKind.resourcesChanged ||
                failure == ChatFailureKind.resourceProcessing)) ||
        configure;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isError
              ? theme.colorScheme.errorContainer.withValues(
                  alpha: isDark ? 0.22 : 0.38,
                )
              : nyx.surface.withValues(alpha: isDark ? 0.72 : 0.88),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: accent.withValues(alpha: isError ? 0.28 : 0.22),
            width: 0.75,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      isError
                          ? Icons.error_outline_rounded
                          : Icons.pause_circle_outline_rounded,
                      size: 16,
                      color: accent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        message,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: nyx.text,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (hasActions) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (onRetry != null)
                      TextButton(
                        onPressed: onRetry,
                        style: TextButton.styleFrom(
                          backgroundColor: theme.colorScheme.secondaryContainer
                              .withValues(alpha: isDark ? 0.55 : 0.75),
                          foregroundColor:
                              theme.colorScheme.onSecondaryContainer,
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          visualDensity: VisualDensity.compact,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          textStyle: theme.textTheme.labelMedium,
                        ),
                        child: const Text('重试原消息'),
                      ),
                    if (onNewResourceSend != null &&
                        (failure == ChatFailureKind.resourcesUnavailable ||
                            failure == ChatFailureKind.resourcesChanged ||
                            failure == ChatFailureKind.resourceProcessing))
                      TextButton(
                        onPressed: onNewResourceSend,
                        style: TextButton.styleFrom(
                          backgroundColor: theme.colorScheme.secondaryContainer
                              .withValues(alpha: isDark ? 0.55 : 0.75),
                          foregroundColor:
                              theme.colorScheme.onSecondaryContainer,
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          visualDensity: VisualDensity.compact,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          textStyle: theme.textTheme.labelMedium,
                        ),
                        child: const Text('按当前设置新发'),
                      ),
                    if (configure)
                      TextButton(
                        onPressed: onConfigure,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          visualDensity: VisualDensity.compact,
                          textStyle: theme.textTheme.labelMedium,
                        ),
                        child: const Text('配置模型'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
