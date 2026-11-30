// 组装供应商名称、协议、地址和遮蔽密钥字段。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';

import '../../domain/models/model_protocol.dart';
import '../view_models/model_provider_view_model.dart';
import 'model_protocol_controls.dart';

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

  String get _addressHint => switch (viewModel.protocol) {
    ModelProtocol.openAiChat => 'https://api.example.com/v1',
    ModelProtocol.anthropicMessages => 'https://api.anthropic.com',
    ModelProtocol.geminiGenerateContent =>
      'https://generativelanguage.googleapis.com',
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ModelProtocolSelector(viewModel: viewModel),
      const SizedBox(height: 18),
      _LabeledConnectionField(
        label: '名称',
        isRequired: true,
        field: TextField(
          key: const Key('provider-name'),
          controller: viewModel.name,
          focusNode: nameFocus,
          enabled: !viewModel.saving,
          decoration: InputDecoration(
            hintText: '填写供应商名称，如 DeepSeek / OpenRouter',
            errorText: viewModel.nameError,
            errorMaxLines: 4,
          ),
          textInputAction: TextInputAction.next,
          onSubmitted: (_) => addressFocus.requestFocus(),
        ),
      ),
      const SizedBox(height: 18),
      _LabeledConnectionField(
        label: '接口地址',
        isRequired: true,
        field: TextField(
          key: const Key('connection-base-url'),
          controller: viewModel.baseUrl,
          focusNode: addressFocus,
          enabled: !viewModel.saving,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            hintText: _addressHint,
            errorText: viewModel.addressError,
            errorMaxLines: 4,
          ),
          onSubmitted: (_) => keyFocus.requestFocus(),
        ),
      ),
      const SizedBox(height: 18),
      _LabeledConnectionField(
        label: 'API Key',
        field: TextField(
          key: const Key('connection-api-key'),
          controller: viewModel.apiKey,
          focusNode: keyFocus,
          enabled: !viewModel.saving,
          obscureText: !viewModel.showKey,
          keyboardType: TextInputType.visiblePassword,
          textInputAction: TextInputAction.done,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          decoration: InputDecoration(
            hintText: 'sk-...',
            errorText: viewModel.keyError,
            errorMaxLines: 4,
            suffixIcon: IconButton(
              tooltip: viewModel.showKey ? '隐藏 API Key' : '显示 API Key',
              onPressed: viewModel.saving ? null : viewModel.toggleKeyVisibility,
              icon: Icon(
                viewModel.showKey
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

class _LabeledConnectionField extends StatelessWidget {
  const _LabeledConnectionField({
    required this.label,
    required this.field,
    this.isRequired = false,
  });

  final String label;
  final TextField field;
  final bool isRequired;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(child: NyxFieldLabel(label, required: isRequired)),
      Semantics(
        container: true,
        label: label,
        isRequired: isRequired ? true : null,
        child: field,
      ),
    ],
  );
}
