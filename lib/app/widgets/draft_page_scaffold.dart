// 为编辑草稿的页面提供统一骨架：保存按钮、保存中禁用、失败原因，以及有修改时的离开确认。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/confirm_discard.dart';
import 'package:nyx/core/widgets/nyx_app_bar_action.dart';
import 'package:nyx/core/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';

/// A page that edits a draft. Going back is free until [hasChanges] says the
/// draft differs from what was opened; from then on it asks first.
class DraftPageScaffold extends StatelessWidget {
  const DraftPageScaffold({
    super.key,
    required this.title,
    required this.changes,
    required this.hasChanges,
    required this.onSave,
    required this.body,
    this.saveLabel,
    this.saveEnabled = true,
    this.busy = false,
    this.error,
    this.actions = const [],
  });

  final String title;

  /// Notifies when [hasChanges] may answer differently, typically the text
  /// controllers of the page.
  final Listenable changes;
  final bool Function() hasChanges;
  final VoidCallback onSave;
  final Widget body;
  final String? saveLabel;

  /// 仅控制保存按钮是否可用，草稿仍可编辑并按修改状态处理返回。
  final bool saveEnabled;

  /// 保存操作进行中，暂停编辑与返回。
  final bool busy;

  /// Why the last save did not go through. Stays above the scrolling body, so
  /// it is seen wherever the page was scrolled to.
  final String? error;

  /// Shown ahead of the save button.
  final List<Widget> actions;

  Future<void> _leave(BuildContext context) async {
    if (await confirmDiscard(context) && context.mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: changes,
    builder: (context, child) => PopScope(
      canPop: !busy && !hasChanges(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !busy) _leave(context);
      },
      child: child!,
    ),
    child: NyxPageScaffold(
      title: title,
      actions: [
        ...actions,
        NyxAppBarPrimaryAction(
          label: saveLabel ?? NyxStrings.of(context).save,
          onPressed: busy || !saveEnabled ? null : onSave,
        ),
      ],
      body: AbsorbPointer(
        absorbing: busy,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RevealedFields(
              visible: error != null,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error ?? '',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(child: body),
          ],
        ),
      ),
    ),
  );
}

/// How a draft page saves: one save at a time, leaving once it went through
/// and staying open with the reason when it did not.
mixin DraftSave<W extends StatefulWidget> on State<W> {
  bool saving = false;
  String? saveError;

  /// Refuses a draft before any attempt to store it.
  void failSave(String reason) => setState(() => saveError = reason);

  /// [store] returns null on success, otherwise the reason to show.
  Future<void> save(Future<String?> Function() store) async {
    if (saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      saving = true;
      saveError = null;
    });
    final failure = await store();
    if (!mounted) return;
    if (failure == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      saving = false;
      saveError = failure;
    });
  }
}
