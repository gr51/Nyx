// 组装角色库页面，协调加载、导入、角色详情与选择回调。
import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
import 'package:nyx/features/library/data/services/nyx_default_characters.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/models/character_export.dart';
import 'package:nyx/features/library/domain/models/character_launch_request.dart';
import 'package:nyx/features/library/domain/repositories/read_only_character_catalog.dart';

import 'package:nyx/features/library/presentation/view_models/character_detail_view_model.dart';
import 'package:nyx/features/library/presentation/view_models/library_view_model.dart';
import 'package:nyx/features/library/presentation/widgets/character_tags_dialog.dart';
import 'package:nyx/features/library/presentation/widgets/library_content.dart';
import 'package:nyx/features/library/presentation/widgets/character_export_feedback.dart';

import '../widgets/character_export_format_dialog.dart';
import 'character_detail_page.dart';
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
    this.hasConversation,
    this.pickPortrait,
    this.pickExpression,
  });

  final Future<SavedCharacter?> Function() onImport;
  final ValueChanged<CharacterCard> onSelect;
  final VoidCallback onOpenSettings;
  final CharacterRepository? repository;
  final ReadOnlyCharacterCatalog? testCatalog;

  /// Enables "继续最近对话" on the detail page when a session exists.
  final CharacterConversationLookup? hasConversation;

  /// Portrait picker shared with the import preview.
  final Future<Uint8List?> Function()? pickPortrait;

  /// 外层提供的表情立绘选择器，独立保留头像与表情的格式校验。
  final Future<Uint8List?> Function()? pickExpression;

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
    NyxDefaultCharacters.seededRevision.addListener(_onDefaultCharactersSeeded);
    unawaited(_viewModel.loadImported());
  }

  void _onDefaultCharactersSeeded() {
    if (!mounted) return;
    unawaited(_viewModel.loadImported());
  }

  Future<void> _import() async {
    if (_importing || _editing || _exportFlowOpen || _viewModel.removalOpen) {
      return;
    }
    _importing = true;
    try {
      final saved = await widget.onImport();
      if (mounted && saved != null) _viewModel.upsertImported(saved.card);
    } finally {
      _importing = false;
    }
  }

  bool _editing = false;

  Future<void> _editCharacter([CharacterCard? card]) async {
    await _openEditor(card);
  }

  /// Returns the card as saved, or null when the editor closed without saving.
  Future<CharacterCard?> _openEditor(CharacterCard? card) async {
    final repository = widget.repository;
    if (repository == null ||
        _editing ||
        _importing ||
        _returningSelection ||
        _viewModel.removalOpen ||
        _exportFlowOpen ||
        card?.source == TestCharacterSource.test) {
      return null;
    }
    _editing = true;
    FocusManager.instance.primaryFocus?.unfocus();
    CharacterCard? result;
    try {
      final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (context) => CharacterEditorPage(
          repository: repository,
          character: card,
          pickPortrait: widget.pickPortrait,
          pickExpression: widget.pickExpression,
          onSaved: (card) => result = card,
        ),
      ));
      if (mounted && saved == true) await _viewModel.loadImported();
    } finally {
      _editing = false;
    }
    if (!mounted || result == null) return null;
    return _viewModel.find(result!.id) ?? result;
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

  bool _detailOpen = false;

  Future<void> _openDetail(CharacterCard card) async {
    if (_detailOpen || _returningSelection || _editing || _importing ||
        _viewModel.removalOpen || _exportFlowOpen) {
      return;
    }
    _detailOpen = true;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final canEdit =
          widget.repository != null && card.source != TestCharacterSource.test;
      final result = await Navigator.of(context).push<CharacterDetailResult>(
        MaterialPageRoute(
          builder: (context) => CharacterDetailPage(
            card: card,
            tags: _viewModel.tagsFor(card),
            hasConversation: widget.hasConversation,
            onEdit: canEdit ? _openEditor : null,
          ),
        ),
      );
      if (!mounted || result == null) return;
      _selectCharacter(result.card, result.request);
    } finally {
      _detailOpen = false;
    }
  }

  void _selectCharacter(CharacterCard card, CharacterLaunchRequest request) {
    if (_returningSelection || _editing || _viewModel.removalOpen || _exportFlowOpen) {
      return;
    }
    _returningSelection = true;
    FocusManager.instance.primaryFocus?.unfocus();
    CharacterLaunchRequest.attach(card, request);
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
        final choice = await chooseCharacterExportFormat(
          context,
          supportsManagedPortrait:
              card.source == TestCharacterSource.imported &&
              card.portraitPath != null,
          supportsCharx: _viewModel.canExportCharx(card),
        );
        if (!mounted || choice == null) return;
        selected = choice;
      }
      final result = await _viewModel.exportCard(card, format: selected);
      if (!mounted || result != CharacterExportResult.saved) return;
      showNyxNotice(
        context,
        NyxStrings.tr(context, '已导出角色卡', 'Character card exported'),
      );
    } on CharacterExportException catch (error) {
      if (!mounted) return;
      final s = NyxStrings.of(context);
      final changeFormat = selected != CharacterExportFormat.json &&
          _viewModel.canChooseExportFormat &&
          characterExportCanChangeFormat(error.issue);
      showNyxNotice(
        context,
        characterExportFailureMessage(error.issue, context: context),
        actionLabel: changeFormat
            ? s.text('更换格式', 'Change Format')
            : s.retry,
        onAction: () => unawaited(
          _exportCharacter(card, format: changeFormat ? null : selected),
        ),
        isError: true,
      );
    } finally {
      _exportFlowOpen = false;
    }
  }

  @override
  void dispose() {
    NyxDefaultCharacters.seededRevision.removeListener(
      _onDefaultCharactersSeeded,
    );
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
    final s = NyxStrings.of(context);
    showNyxNotice(
      context,
      s.text('无法更新收藏，请重试。', 'Could not update favorite. Please retry.'),
      actionLabel: s.retry,
      onAction: () => _favorite(card),
      isError: true,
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
    final s = NyxStrings.of(context);
    return NyxPageScaffold(
      title: s.charactersTitle,
      actions: [
        if (widget.repository != null)
          IconButton(
            tooltip: s.text('新建角色', 'New Character'),
            onPressed: _editCharacter,
            icon: const Icon(Icons.person_add_alt_1_outlined),
          ),
        IconButton(
          tooltip: s.text('导入角色卡', 'Import Character Card'),
          onPressed: _import,
          icon: const Icon(Icons.file_upload_outlined),
        ),
        IconButton(
          tooltip: s.settingsTitle,
          onPressed: _openSettings,
          icon: const Icon(Icons.settings_outlined),
        ),
      ],
      body: ListenableBuilder(
        listenable: _viewModel,
        builder: (context, _) => LibraryContent(
          viewModel: _viewModel,
          onSelect: (card) => unawaited(_openDetail(card)),
          onFavorite: _favorite,
          onEditTags: _editTags,
          onEditCharacter: widget.repository == null ? null : _editCharacter,
          onRemove: _removeCharacter,
          onExport: _viewModel.canExport
              ? (card) => unawaited(_exportCharacter(card))
              : null,
          exportingId: _viewModel.exportingId,
          onImport: _import,
          loadStatus: _loadStatus(context),
          testLoadFailed: _viewModel.testLoadFailed,
        ),
      ),
    );
  }

  Widget? _loadStatus(BuildContext context) {
    final s = NyxStrings.of(context);
    if (_viewModel.loading) {
      return LinearProgressIndicator(
        semanticsLabel: s.text('正在加载角色', 'Loading characters'),
      );
    }
    if (!_viewModel.loadFailed && !_viewModel.organizationLoadFailed) {
      return null;
    }
    return ListTile(
      title: Text(
        _viewModel.loadFailed
            ? s.text('无法加载已导入的角色卡', 'Could not load imported character cards')
            : s.text('无法加载收藏与本地标签', 'Could not load favorites and local tags'),
      ),
      trailing: IconButton(
        tooltip: s.text('重新加载角色', 'Reload characters'),
        onPressed: _viewModel.loadImported,
        icon: const Icon(Icons.refresh),
      ),
    );
  }
}
