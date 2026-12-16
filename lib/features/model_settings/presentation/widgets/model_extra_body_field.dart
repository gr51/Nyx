// 编辑随每次请求合并的 JSON 请求体参数，输入中途不提示，离开字段或保存被拒后才显示错误。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../view_models/model_provider_view_model.dart';

class ModelExtraBodyField extends StatefulWidget {
  const ModelExtraBodyField({
    super.key,
    required this.viewModel,
    required this.focusNode,
    required this.rejectedSaves,
  });

  final ModelProviderViewModel viewModel;
  final FocusNode focusNode;

  /// How many saves this field has blocked. Each one shows the error at once.
  final int rejectedSaves;

  @override
  State<ModelExtraBodyField> createState() => _ModelExtraBodyFieldState();
}

class _ModelExtraBodyFieldState extends State<ModelExtraBodyField> {
  // An object is invalid until its closing brace, so the error waits until the
  // field is left. Once shown it stays until the text is valid again.
  late bool _shown = _invalid && !widget.focusNode.hasFocus;

  bool get _invalid => widget.viewModel.extraBodyErrorKind != null;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_sync);
    widget.viewModel.addListener(_sync);
  }

  @override
  void didUpdateWidget(ModelExtraBodyField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_sync);
      widget.focusNode.addListener(_sync);
    }
    if (oldWidget.viewModel != widget.viewModel) {
      oldWidget.viewModel.removeListener(_sync);
      widget.viewModel.addListener(_sync);
    }
    if (oldWidget.rejectedSaves != widget.rejectedSaves) _shown = _invalid;
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_sync);
    widget.viewModel.removeListener(_sync);
    super.dispose();
  }

  void _sync() {
    final shown = _invalid && (_shown || !widget.focusNode.hasFocus);
    if (shown != _shown) setState(() => _shown = shown);
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: const Key('provider-extra-body'),
    controller: widget.viewModel.extraBody,
    focusNode: widget.focusNode,
    enabled: !widget.viewModel.saving,
    minLines: 2,
    maxLines: 6,
    keyboardType: TextInputType.multiline,
    autocorrect: false,
    enableSuggestions: false,
    smartDashesType: SmartDashesType.disabled,
    smartQuotesType: SmartQuotesType.disabled,
    style: Theme.of(
      context,
    ).textTheme.bodyMedium?.copyWith(fontFamily: 'monospace'),
    decoration: InputDecoration(
      labelText: NyxStrings.tr(context, '请求体参数', 'Extra body (JSON)'),
      hintText: '{"top_k": 40}',
      alignLabelWithHint: true,
      errorText: _shown ? widget.viewModel.extraBodyError : null,
      errorMaxLines: 4,
    ),
  );
}
