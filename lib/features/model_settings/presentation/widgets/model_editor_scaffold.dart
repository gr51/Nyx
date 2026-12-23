// 复用编辑页的保存、退出确认和只返回一层的导航，阻止保存期间重复操作。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_app_bar_action.dart';

import '../../domain/models/model_configuration.dart';
import 'model_catalog_dialog.dart';

final class ModelEditorResult {
  const ModelEditorResult({this.configuration, this.editGroupId});
  final ModelConfiguration? configuration;
  final String? editGroupId;
}

Future<bool> confirmModelDiscard(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      animationStyle: modelDialogAnimation(context),
      builder: (context) {
        final s = NyxStrings.of(context);
        return AlertDialog(
          title: Text(s.text('放弃更改？', 'Discard changes?')),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(s.text('继续编辑', 'Continue editing')),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(s.text('放弃更改', 'Discard')),
            ),
          ],
        );
      },
    ) ==
    true;

class ModelEditorScaffold extends StatefulWidget {
  const ModelEditorScaffold({
    super.key,
    required this.title,
    required this.dirty,
    required this.saving,
    required this.onSave,
    required this.body,
  });
  final String title;
  final bool dirty;
  final bool saving;
  final Future<ModelConfiguration?> Function() onSave;
  final Widget body;
  @override
  State<ModelEditorScaffold> createState() => ModelEditorScaffoldState();
}

class ModelEditorScaffoldState extends State<ModelEditorScaffold> {
  bool _exiting = false, _submitting = false, _confirming = false;

  Future<void> _save() async {
    if (_submitting || widget.saving || _confirming) return;
    setState(() => _submitting = true);
    final saved = await widget.onSave();
    if (!mounted) return;
    if (saved == null) {
      setState(() => _submitting = false);
      return;
    }
    // The view model may have been edited programmatically during the write.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    if (widget.dirty) {
      setState(() => _submitting = false);
      return;
    }
    _exit(ModelEditorResult(configuration: saved));
  }

  void _exit(ModelEditorResult? result) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _exiting = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (ModalRoute.isCurrentOf(context) ?? false)) {
        Navigator.of(context).pop(result);
      }
    });
  }

  Future<void> openReferencedGroup(String id) async {
    if (widget.saving || _submitting || _confirming) return;
    _confirming = true;
    final leave = !widget.dirty || await confirmModelDiscard(context);
    _confirming = false;
    if (mounted && leave) _exit(ModelEditorResult(editGroupId: id));
  }

  Future<void> _back(bool didPop) async {
    if (didPop ||
        widget.saving ||
        _submitting ||
        _confirming ||
        !widget.dirty) {
      return;
    }
    _confirming = true;
    final discard = await confirmModelDiscard(context);
    _confirming = false;
    if (mounted && discard) _exit(null);
  }

  @override
  Widget build(BuildContext context) => PopScope<ModelEditorResult>(
    canPop: _exiting || (!widget.saving && !_submitting && !widget.dirty),
    onPopInvokedWithResult: (didPop, _) => _back(didPop),
    child: NyxPageScaffold(
      title: widget.title,
      actions: [
        if (widget.saving || _submitting)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 14),
            child: Center(
              child: SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  semanticsLabel: NyxStrings.of(context).save,
                ),
              ),
            ),
          )
        else
          NyxAppBarPrimaryAction(
            key: const Key('model-editor-save'),
            label: NyxStrings.of(context).save,
            onPressed: _save,
          ),
      ],
      body: widget.body,
    ),
  );
}
