// 组装角色库页面，协调加载、导入与角色选择回调。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_export.dart';
import 'package:nyx/features/library/domain/repositories/read_only_character_catalog.dart';

import 'package:nyx/features/library/presentation/view_models/library_view_model.dart';
import 'package:nyx/features/library/presentation/widgets/character_tags_dialog.dart';
import 'package:nyx/features/library/presentation/widgets/library_content.dart';
import 'package:nyx/features/library/presentation/widgets/character_export_feedback.dart';

import '../widgets/character_export_format_dialog.dart';
import 'character_editor_page.dart';
import '../widgets/character_removal_dialog.dart';

/// Character library as a pushed destination; the app owns the root scene.
class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.onImport,
    required this.onSelect,
    required this.onOpenSettings,
    this.repository,
    this.testCatalog,
  });

  final Future<SavedCharacter?> Function() onImport;
  final ValueChanged<CharacterCard> onSelect;
  final VoidCallback onOpenSettings;
  final CharacterRepository? repository;
  final ReadOnlyCharacterCatalog? testCatalog;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  late final _viewModel = LibraryViewModel(
    repository: widget.repository,
    testCatalog: widget.testCatalog,
  );
  bool _returningSelection = false;
  bool _importing = false;
  bool _exportFlowOpen = false;

  @override
  void initState() {
    super.initState();
    unawaited(_viewModel.loadImported());
  }

  Future<void> _import() async {
    if (_importing || _editing || _exportFlowOpen || _viewModel.removalOpen) {
      return;
    }
    _importing = true;
    try {
      final saved = await widget.onImport();
      if (mounted && saved != null) await _viewModel.loadImported();
    } finally {
      _importing = false;
    }
  }

  bool _editing = false;

  Future<void> _editCharacter([CharacterCard? card]) async {
    final repository = widget.repository;
    if (repository == null ||
        _editing ||
        _importing ||
        _returningSelection ||
        _viewModel.removalOpen ||
        _exportFlowOpen ||
        card?.source == TestCharacterSource.test) {
      return;
    }
    _editing = true;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (context) => CharacterEditorPage(repository: repository, character: card),
      ));
      if (mounted && saved == true) await _viewModel.loadImported();
    } finally {
      _editing = false;
    }
  }

  Future<void> _removeCharacter(CharacterCard card) async {
    if (_editing ||
        _importing ||
        _returningSelection ||
        _exportFlowOpen ||
        !_viewModel.beginRemoval(card)) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      await showDialog<void>(context: context, barrierDismissible: false,
        builder: (_) => CharacterRemovalDialog(viewModel: _viewModel, name: card.name));
    } finally {
      if (mounted) _viewModel.cancelRemoval();
    }
  }

  void _selectCharacter(CharacterCard card) {
    if (_returningSelection || _editing || _viewModel.removalOpen || _exportFlowOpen) {
      return;
    }
    _returningSelection = true;
    FocusManager.instance.primaryFocus?.unfocus();
    widget.onSelect(card);
  }

  Future<void> _exportCharacter(
    CharacterCard card, {
    CharacterExportFormat? format,
  }) async {
    if (_exportFlowOpen || _importing || _editing || _returningSelection ||
        _viewModel.removalOpen) {
      return;
    }
    _exportFlowOpen = true;
    FocusManager.instance.primaryFocus?.unfocus();
    var selected = format ?? CharacterExportFormat.json;
    try {
      if (format == null && _viewModel.canChooseExportFormat) {
        final supportsCharx = await _viewModel.canExportCharx(card);
        if (!mounted) return;
        final choice = await chooseCharacterExportFormat(
          context,
          supportsManagedPortrait:
              card.source == TestCharacterSource.imported && card.portraitPath != null,
          supportsCharx: supportsCharx,
        );
        if (!mounted || choice == null) return;
        selected = choice;
      }
      final result = await _viewModel.exportCard(card, format: selected);
      if (!mounted || result != CharacterExportResult.saved) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已导出角色卡')),
      );
    } on CharacterExportException catch (error) {
      if (!mounted) return;
      final changeFormat = selected != CharacterExportFormat.json &&
          _viewModel.canChooseExportFormat &&
          characterExportCanChangeFormat(error.issue);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(characterExportFailureMessage(error.issue)),
          action: SnackBarAction(
            label: changeFormat ? '更换格式' : '重试',
            onPressed: () => unawaited(
              _exportCharacter(card, format: changeFormat ? null : selected),
            ),
          ),
        ),
      );
    } finally {
      _exportFlowOpen = false;
    }
  }

  @override
  void dispose() {
    _viewModel.dispose();
    super.dispose();
  }

  void _openSettings() {
    FocusManager.instance.primaryFocus?.unfocus();
    widget.onOpenSettings();
  }

  Future<void> _favorite(CharacterCard card) async {
    final saved = await _viewModel.toggleFavorite(card);
    if (!mounted || saved) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('无法更新收藏，请重试。'),
        action: SnackBarAction(label: '重试', onPressed: () => _favorite(card)),
      ),
    );
  }

  void _editTags(CharacterCard card) {
    FocusManager.instance.primaryFocus?.unfocus();
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => CharacterTagsDialog(
        name: card.name,
        sourceTags: card.tags,
        localTags: _viewModel.organizationFor(card).tags,
        onSave: (tags) => _viewModel.updateTags(card, tags),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return NyxPageScaffold(
      title: '角色',
      actions: [
        if (widget.repository != null)
          IconButton(
            tooltip: '新建角色',
            onPressed: _editCharacter,
            icon: const Icon(Icons.person_add_alt_1_outlined),
          ),
        IconButton(
          tooltip: '设置',
          onPressed: _openSettings,
          icon: const Icon(Icons.settings_outlined),
        ),
      ],
      body: ListenableBuilder(
        listenable: _viewModel,
        builder: (context, _) => LibraryContent(
          viewModel: _viewModel,
          onSelect: _selectCharacter,
          onFavorite: _favorite,
          onEditTags: _editTags,
          onEditCharacter: widget.repository == null ? null : _editCharacter,
          onRemove: _removeCharacter,
          onExport: _viewModel.canExport
              ? (card) => unawaited(_exportCharacter(card))
              : null,
          exportingId: _viewModel.exportingId,
          onImport: _import,
          loadStatus: _loadStatus(),
          testLoadFailed: _viewModel.testLoadFailed,
        ),
      ),
    );
  }

  Widget? _loadStatus() {
    if (_viewModel.loading) {
      return const LinearProgressIndicator(semanticsLabel: '正在加载角色');
    }
    if (!_viewModel.loadFailed && !_viewModel.organizationLoadFailed) {
      return null;
    }
    return ListTile(
      title: Text(_viewModel.loadFailed ? '无法加载已导入的角色卡' : '无法加载收藏与本地标签'),
      trailing: IconButton(
        tooltip: '重新加载角色',
        onPressed: _viewModel.loadImported,
        icon: const Icon(Icons.refresh),
      ),
    );
  }
}
