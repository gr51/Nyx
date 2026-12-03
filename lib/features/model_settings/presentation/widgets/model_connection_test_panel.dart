// 在供应商编辑页内发起、取消并展示一次真实连接测试，结果直接显示在表单中。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/model_connection_test.dart';
import '../view_models/model_provider_view_model.dart';

class ModelConnectionTestPanel extends StatelessWidget {
  const ModelConnectionTestPanel({super.key, required this.viewModel});

  final ModelProviderViewModel viewModel;

  static String failureReason(ModelConnectionTestFailureKind kind) =>
      switch (kind) {
        ModelConnectionTestFailureKind.invalidConnection =>
          '检查接口地址、API Key 和高级参数。',
        ModelConnectionTestFailureKind.noModel => '先添加一个模型再测试。',
        ModelConnectionTestFailureKind.unauthorized => 'API Key 无效或未授权。',
        ModelConnectionTestFailureKind.modelNotFound => '模型不存在或接口地址有误。',
        ModelConnectionTestFailureKind.rateLimited => '额度不足或请求过于频繁。',
        ModelConnectionTestFailureKind.network => '网络不可达或域名解析失败。',
        ModelConnectionTestFailureKind.timeout => '30 秒内没有收到回复。',
        ModelConnectionTestFailureKind.server => '服务端出错。',
        ModelConnectionTestFailureKind.redirect => '地址发生跳转，请填写最终地址。',
        ModelConnectionTestFailureKind.emptyReply => '服务没有返回内容。',
        ModelConnectionTestFailureKind.invalidResponse => '回复格式不兼容，检查接口协议。',
        ModelConnectionTestFailureKind.request => '请求失败，检查地址和网络。',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final testing = viewModel.testing;
    final model = viewModel.testModelId ?? viewModel.modelIds.firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '测试会发送真实请求，可能计费',
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        if (model != null)
          Text(
            '模型 $model',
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
                  label: const Text('取消'),
                )
              : OutlinedButton(
                  key: const Key('provider-test-connection'),
                  onPressed: viewModel.saving
                      ? null
                      : () {
                          FocusManager.instance.primaryFocus?.unfocus();
                          viewModel.testConnection();
                        },
                  child: const Text('测试连接'),
                ),
        ),
        Semantics(
          container: true,
          liveRegion: true,
          child: switch (viewModel.testResult) {
            null => const SizedBox.shrink(),
            ModelConnectionTestSuccess(
              :final firstTokenLatency,
              :final excerpt,
            ) =>
              _ResultText(
                [
                  '连接成功',
                  '首字延迟 ${firstTokenLatency.inMilliseconds} ms',
                  if (excerpt.isNotEmpty) excerpt,
                ].join(' · '),
                color: theme.colorScheme.primary,
              ),
            ModelConnectionTestFailure(
              :final kind,
              :final statusCode,
              :final summary,
            ) =>
              _ResultText(
                [
                  '${statusCode == null ? '' : 'HTTP $statusCode · '}'
                      '${failureReason(kind)}',
                  ?summary,
                ].join('\n'),
                color: theme.colorScheme.error,
              ),
          },
        ),
      ],
    );
  }
}

class _ResultText extends StatelessWidget {
  const _ResultText(this.text, {required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color),
    ),
  );
}
