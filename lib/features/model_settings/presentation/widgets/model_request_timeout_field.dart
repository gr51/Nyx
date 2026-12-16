// 编辑单个供应商连接的请求超时秒数，留空时沿用传输层默认时限。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/model_connection.dart';
import '../view_models/model_provider_view_model.dart';

class ModelRequestTimeoutField extends StatelessWidget {
  const ModelRequestTimeoutField({
    super.key,
    required this.viewModel,
    required this.focusNode,
  });

  /// 与 HttpChatGenerationRepository 的默认总时限一致，仅用于输入提示。
  static const defaultSeconds = 1200;

  final ModelProviderViewModel viewModel;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('provider-request-timeout'),
          controller: viewModel.requestTimeout,
          focusNode: focusNode,
          enabled: !viewModel.saving,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: s.text('请求超时（秒）', 'Request timeout (s)'),
            hintText: s.text('默认 $defaultSeconds', 'Default $defaultSeconds'),
            helperText: s.text(
              '单次请求从发出到收完回复的最长时间',
              'Maximum total time from sending a request to receiving the full reply',
            ),
            helperMaxLines: 4,
            errorText: viewModel.timeoutError,
            errorMaxLines: 4,
          ),
        ),
        const SizedBox(height: 14),
        DropdownButtonFormField<int>(
          key: const Key('provider-max-retries'),
          initialValue: viewModel.maxRetries,
          decoration: InputDecoration(
            labelText: s.text('失败自动重试次数', 'Auto retry count'),
            helperText: s.text(
              '遇到超时、网络中断、429 或 5xx 且尚未收到正文时自动重试',
              'Automatically retry on timeout, network drop, 429, or 5xx before any output arrives',
            ),
            helperMaxLines: 3,
          ),
          items: [
            for (
              var count = ModelConnection.minMaxRetries;
              count <= ModelConnection.maxMaxRetries;
              count++
            )
              DropdownMenuItem<int>(
                value: count,
                child: Text(
                  count == 0
                      ? s.text('不重试（0 次）', 'No retry (0)')
                      : s.text('$count 次', '$count'),
                ),
              ),
          ],
          onChanged: viewModel.saving
              ? null
              : (value) {
                  if (value != null) viewModel.setMaxRetries(value);
                },
        ),
      ],
    );
  }
}
