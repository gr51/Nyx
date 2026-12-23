// 编辑单个自定义请求头，值按凭据遮蔽，被拒绝时保留输入并在对应字段下提示。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/model_request_parameters_validation.dart';
import '../view_models/model_provider_view_model.dart';
import 'model_catalog_dialog.dart';

/// Adds a header, or edits the one called [name].
///
/// A rejected entry keeps the dialog open; leaving it any other way drops the
/// rejection, which would otherwise block saving the provider.
Future<void> showModelHeaderEditor(
  BuildContext context, {
  required ModelProviderViewModel viewModel,
  String? name,
}) async {
  final saved = await showDialog<bool>(
    context: context,
    animationStyle: modelDialogAnimation(context),
    builder: (_) => _HeaderDialog(viewModel: viewModel, original: name),
  );
  if (saved != true && viewModel.headerErrorKind != null) {
    viewModel.clearHeaderError();
  }
}

class _HeaderDialog extends StatefulWidget {
  const _HeaderDialog({required this.viewModel, this.original});

  final ModelProviderViewModel viewModel;
  final String? original;

  @override
  State<_HeaderDialog> createState() => _HeaderDialogState();
}

class _HeaderDialogState extends State<_HeaderDialog> {
  late final _name = TextEditingController(text: widget.original);
  late final _value = TextEditingController(
    text: widget.viewModel.headers[widget.original],
  );
  final _valueFocus = FocusNode();
  bool _show = false;

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    _valueFocus.dispose();
    super.dispose();
  }

  // Typing answers a rejection, as it does for the fields on the page.
  void _edited(String _) {
    if (widget.viewModel.headerErrorKind != null) {
      widget.viewModel.clearHeaderError();
    }
    setState(() {});
  }

  void _submit() {
    // Names hold no spaces and HTTP ignores the ones around a value, so the
    // space a keyboard or a paste leaves behind is not worth a rejection.
    final name = _name.text.trim(), value = _value.text.trim();
    if (name.isEmpty) return;
    final original = widget.original;
    final saved = original == null
        ? widget.viewModel.addHeader(name: name, value: value)
        : widget.viewModel.updateHeader(
            originalName: original,
            name: name,
            value: value,
          );
    if (saved) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.viewModel,
    builder: (context, _) {
      final s = NyxStrings.of(context);
      final message = widget.viewModel.headerError;
      final aboutValue =
          widget.viewModel.headerErrorKind ==
          ModelRequestParametersFailureKind.invalidHeaderValue;
      return AlertDialog(
        title: Text(
          widget.original == null
              ? s.text('添加请求头', 'Add Header')
              : s.text('编辑请求头', 'Edit Header'),
        ),
        scrollable: true,
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('provider-header-name'),
                controller: _name,
                autofocus: widget.original == null,
                keyboardType: TextInputType.visiblePassword,
                textInputAction: TextInputAction.next,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: s.text('名称', 'Name'),
                  hintText: 'X-Api-Key',
                  errorText: aboutValue ? null : message,
                  errorMaxLines: 4,
                ),
                onChanged: _edited,
                onSubmitted: (_) => _valueFocus.requestFocus(),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('provider-header-value'),
                controller: _value,
                focusNode: _valueFocus,
                autofocus: widget.original != null,
                obscureText: !_show,
                keyboardType: TextInputType.visiblePassword,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                enableSuggestions: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                decoration: InputDecoration(
                  labelText: s.text('值', 'Value'),
                  errorText: aboutValue ? message : null,
                  errorMaxLines: 4,
                  suffixIcon: IconButton(
                    tooltip: _show
                        ? s.text('隐藏值', 'Hide value')
                        : s.text('显示值', 'Show value'),
                    onPressed: () => setState(() => _show = !_show),
                    icon: Icon(
                      _show
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                  ),
                ),
                onChanged: _edited,
                onSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(s.cancel),
          ),
          FilledButton(
            key: const Key('provider-header-confirm'),
            onPressed: _name.text.trim().isEmpty ? null : _submit,
            child: Text(s.confirm),
          ),
        ],
      );
    },
  );
}
