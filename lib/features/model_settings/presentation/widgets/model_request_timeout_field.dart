// 编辑单个供应商连接的请求超时秒数，留空时沿用传输层默认时限。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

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
  Widget build(BuildContext context) => TextField(
    key: const Key('provider-request-timeout'),
    controller: viewModel.requestTimeout,
    focusNode: focusNode,
    enabled: !viewModel.saving,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    decoration: InputDecoration(
      labelText: '请求超时（秒）',
      hintText: '默认 $defaultSeconds',
      helperText: '单次请求从发出到收完回复的最长时间',
      helperMaxLines: 4,
      errorText: viewModel.timeoutError,
      errorMaxLines: 4,
    ),
  );
}
