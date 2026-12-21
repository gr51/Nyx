// 组装供应商名称、协议、地址和遮蔽密钥字段，内置供应商的密钥字段旁提供获取 Key 的外部链接。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';

import '../../domain/models/model_protocol.dart';
import '../view_models/model_provider_view_model.dart';
import 'model_protocol_controls.dart';
import 'model_provider_key_links.dart';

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
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ModelProtocolSelector(viewModel: viewModel),
        const SizedBox(height: 16),
        ModelStreamingSelector(viewModel: viewModel),
        const SizedBox(height: 18),
        _LabeledConnectionField(
          label: s.text('名称', 'Name'),
          isRequired: true,
          field: TextField(
            key: const Key('provider-name'),
            controller: viewModel.name,
            focusNode: nameFocus,
            enabled: !viewModel.saving,
            decoration: InputDecoration(
              hintText: s.text(
                '填写供应商名称，如 DeepSeek / OpenRouter',
                'Enter provider name, e.g. DeepSeek / OpenRouter',
              ),
              errorText: viewModel.nameError,
              errorMaxLines: 4,
            ),
            textInputAction: TextInputAction.next,
            onSubmitted: (_) => addressFocus.requestFocus(),
          ),
        ),
        const SizedBox(height: 18),
        _LabeledConnectionField(
          label: s.text('接口地址', 'Base URL'),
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
          trailing: _GetKeyButton(
            link: ModelProviderKeyLinks.forBaseUrl(viewModel.baseUrl.text),
          ),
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
                tooltip: viewModel.showKey
                    ? s.text('隐藏 API Key', 'Hide API Key')
                    : s.text('显示 API Key', 'Show API Key'),
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(kMinInteractiveDimension),
                  visualDensity: VisualDensity.standard,
                ),
                onPressed: viewModel.saving
                    ? null
                    : viewModel.toggleKeyVisibility,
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
}

/// 用外部浏览器打开供应商官方的 Key 管理页；自定义供应商没有链接时不占位。
class _GetKeyButton extends StatelessWidget {
  const _GetKeyButton({required this.link});

  final Uri? link;

  Future<void> _open(BuildContext context, Uri link) async {
    var opened = false;
    try {
      opened = await launchUrl(link, mode: LaunchMode.externalApplication);
    } on Exception {
      opened = false;
    }
    if (!opened && context.mounted) {
      showNyxNotice(
        context,
        NyxStrings.tr(
          context,
          '无法打开浏览器，请手动访问 ${link.host}',
          'Could not open browser. Visit ${link.host} manually.',
        ),
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final link = this.link;
    if (link == null) return const SizedBox.shrink();
    return TextButton.icon(
      key: const Key('connection-get-key'),
      onPressed: () => _open(context, link),
      style: TextButton.styleFrom(
        minimumSize: const Size.square(kMinInteractiveDimension),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.padded,
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      icon: const Icon(Icons.open_in_new_rounded, size: 16),
      label: Text(NyxStrings.tr(context, '获取 Key', 'Get Key')),
    );
  }
}

class _LabeledConnectionField extends StatelessWidget {
  const _LabeledConnectionField({
    required this.label,
    required this.field,
    this.isRequired = false,
    this.trailing,
  });

  final String label;
  final TextField field;
  final bool isRequired;

  /// 标签行右侧的附加操作。
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (trailing == null)
        ExcludeSemantics(child: NyxFieldLabel(label, required: isRequired))
      else
        OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 8,
          children: [
            ExcludeSemantics(child: NyxFieldLabel(label, required: isRequired)),
            Padding(padding: const EdgeInsets.only(bottom: 2), child: trailing),
          ],
        ),
      Semantics(
        container: true,
        label: label,
        isRequired: isRequired ? true : null,
        child: field,
      ),
    ],
  );
}
