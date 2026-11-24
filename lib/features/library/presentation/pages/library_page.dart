// 组装角色库页面，协调加载、导入与角色选择回调。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/features/library/data/repositories/test_character_catalog.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/presentation/view_models/library_view_model.dart';
import 'package:nyx/features/library/presentation/widgets/library_content.dart';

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
  final TestCharacterCatalog? testCatalog;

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

  @override
  void initState() {
    super.initState();
    unawaited(_viewModel.loadImported());
  }

  Future<void> _import() async {
    if (_importing) return;
    _importing = true;
    try {
      final saved = await widget.onImport();
      if (mounted && saved != null) await _viewModel.loadImported();
    } finally {
      _importing = false;
    }
  }

  void _selectCharacter(CharacterCard card) {
    if (_returningSelection) return;
    _returningSelection = true;
    FocusManager.instance.primaryFocus?.unfocus();
    widget.onSelect(card);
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

  @override
  Widget build(BuildContext context) {
    return NyxPageScaffold(
      title: '角色',
      actions: [
        IconButton(
          tooltip: '设置',
          onPressed: _openSettings,
          icon: const Icon(Icons.settings_outlined),
        ),
      ],
      body: ListenableBuilder(
        listenable: _viewModel,
        builder: (context, _) => LibraryContent(
          query: _viewModel.query,
          filter: _viewModel.filter,
          characters: _viewModel.visibleCharacters.toList(growable: false),
          onSelect: _selectCharacter,
          onQueryChanged: _viewModel.updateQuery,
          onFilterChanged: _viewModel.updateFilter,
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
    if (!_viewModel.loadFailed) return null;
    return ListTile(
      title: const Text('无法加载已导入的角色卡'),
      trailing: IconButton(
        tooltip: '重新加载角色',
        onPressed: _viewModel.loadImported,
        icon: const Icon(Icons.refresh),
      ),
    );
  }
}
