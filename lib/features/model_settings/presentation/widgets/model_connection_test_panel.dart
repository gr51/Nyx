// 在供应商编辑页内发起、取消并展示一次真实连接测试，结果直接显示在表单中。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';

import '../../domain/models/model_connection_test.dart';
import '../view_models/model_provider_view_model.dart';

class ModelConnectionTestPanel extends StatelessWidget {
  const ModelConnectionTestPanel({super.key, required this.viewModel});

  final ModelProviderViewModel viewModel;

  static String failureReason(
    ModelConnectionTestFailureKind kind, [
    BuildContext? context,
  ]) {
    String tr(String zh, String en) =>
        context == null ? zh : NyxStrings.tr(context, zh, en);
    return switch (kind) {
      ModelConnectionTestFailureKind.invalidConnection => tr(
        '检查接口地址、API Key 和高级参数。',
        'Check Base URL, API Key, and advanced settings.',
      ),
      ModelConnectionTestFailureKind.noModel => tr(
        '先添加一个模型再测试。',
        'Add a model before testing.',
      ),
      ModelConnectionTestFailureKind.unauthorized => tr(
        'API Key 无效或未授权。',
        'Invalid or unauthorized API Key.',
      ),
      ModelConnectionTestFailureKind.modelNotFound => tr(
        '模型不存在或接口地址有误。',
        'Model not found or invalid Base URL.',
      ),
      ModelConnectionTestFailureKind.rateLimited => tr(
        '额度不足或请求过于频繁。',
        'Quota exceeded or rate limited.',
      ),
      ModelConnectionTestFailureKind.network => tr(
        '网络不可达或域名解析失败。',
        'Network unreachable or DNS lookup failed.',
      ),
      ModelConnectionTestFailureKind.timeout => tr(
        '30 秒内没有收到回复。',
        'No response received within 30 seconds.',
      ),
      ModelConnectionTestFailureKind.server => tr('服务端出错。', 'Server error.'),
      ModelConnectionTestFailureKind.redirect => tr(
        '地址发生跳转，请填写最终地址。',
        'URL redirected; enter the final URL.',
      ),
      ModelConnectionTestFailureKind.emptyReply => tr(
        '服务没有返回内容。',
        'Service returned an empty response.',
      ),
      ModelConnectionTestFailureKind.invalidResponse => tr(
        '回复格式不兼容，检查接口协议。',
        'Incompatible response format; check protocol.',
      ),
      ModelConnectionTestFailureKind.request => tr(
        '请求失败，检查地址和网络。',
        'Request failed; check URL and network.',
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final s = NyxStrings.of(context);
    final testing = viewModel.testing;
    final model = viewModel.testModelId ?? viewModel.modelIds.firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          s.text(
            '测试会发送真实请求，可能计费',
            'Test sends a real request and may incur charges',
          ),
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        if (model != null)
          Text(
            s.text('模型 $model', 'Model $model'),
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: testing
              ? TextButton.icon(
                  key: const Key('provider-test-cancel'),
                  onPressed: viewModel.cancelConnectionTest,
                  icon: const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  label: Text(s.cancel),
                )
              : OutlinedButton(
                  key: const Key('provider-test-connection'),
                  onPressed: viewModel.saving
                      ? null
                      : () {
                          FocusManager.instance.primaryFocus?.unfocus();
                          viewModel.testConnection();
                        },
                  child: Text(s.text('测试连接', 'Test connection')),
                ),
        ),
        switch (viewModel.testResult) {
          null => const SizedBox.shrink(),
          ModelConnectionTestSuccess(
            :final firstTokenLatency,
            :final excerpt,
          ) =>
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: NyxStatusBanner(
                tone: NyxStatusTone.success,
                message: [
                  s.text('连接成功', 'Connected'),
                  s.text(
                    '首字延迟 ${firstTokenLatency.inMilliseconds} ms',
                    'TTFT ${firstTokenLatency.inMilliseconds} ms',
                  ),
                  if (excerpt.isNotEmpty) excerpt,
                ].join(' · '),
              ),
            ),
          ModelConnectionTestFailure(
            :final kind,
            :final statusCode,
            :final summary,
          ) =>
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: NyxStatusBanner(
                message: [
                  '${statusCode == null ? '' : 'HTTP $statusCode · '}'
                      '${failureReason(kind, context)}',
                  ?summary,
                ].join('\n'),
              ),
            ),
        },
      ],
    );
  }
}
