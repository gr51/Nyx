// 组装供应商名称、地址和遮蔽密钥字段，不显示协议标签或无效占位。
import 'package:material_ui/material_ui.dart';

import '../view_models/model_provider_view_model.dart';

class ModelConnectionForm extends StatelessWidget {
  const ModelConnectionForm({
    super.key,
    required this.viewModel,
    required this.nameFocus,
    required this.addressFocus,
    required this.keyFocus,
  });
  final ModelProviderViewModel viewModel;
  final FocusNode nameFocus, addressFocus, keyFocus;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        key: const Key('provider-name'),
        controller: viewModel.name,
        focusNode: nameFocus,
        enabled: !viewModel.saving,
        decoration: InputDecoration(
          labelText: '名称',
          errorText: viewModel.nameError,
          errorMaxLines: 4,
        ),
        textInputAction: TextInputAction.next,
        onSubmitted: (_) => addressFocus.requestFocus(),
      ),
      const SizedBox(height: 20),
      TextField(
        key: const Key('connection-base-url'),
        controller: viewModel.baseUrl,
        focusNode: addressFocus,
        enabled: !viewModel.saving,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.next,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: '接口地址',
          hintText: 'https://api.example.com/v1',
          errorText: viewModel.addressError,
          errorMaxLines: 4,
        ),
        onSubmitted: (_) => keyFocus.requestFocus(),
      ),
      const SizedBox(height: 20),
      TextField(
        key: const Key('connection-api-key'),
        controller: viewModel.apiKey,
        focusNode: keyFocus,
        enabled: !viewModel.saving,
        obscureText: !viewModel.showKey,
        keyboardType: TextInputType.visiblePassword,
        textInputAction: TextInputAction.done,
        autocorrect: false,
        enableSuggestions: false,
        smartDashesType: SmartDashesType.disabled,
        smartQuotesType: SmartQuotesType.disabled,
        decoration: InputDecoration(
          labelText: 'API Key',
          errorText: viewModel.keyError,
          errorMaxLines: 4,
          suffixIcon: IconButton(
            tooltip: viewModel.showKey ? '隐藏 API Key' : '显示 API Key',
            onPressed: !viewModel.saving ? viewModel.toggleKeyVisibility : null,
            icon: Icon(
              viewModel.showKey
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
            ),
          ),
        ),
      ),
    ],
  );
}
