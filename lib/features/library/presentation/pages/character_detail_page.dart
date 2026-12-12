// 组装角色详情页：展示立绘与资料、选择开场白，并发起新对话、继续最近对话或编辑。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/platform/local_image_provider.dart';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_launch_request.dart';
import '../view_models/character_detail_view_model.dart';
import '../widgets/character_detail_header.dart';
import '../widgets/character_opening_list.dart';

typedef CharacterDetailResult = ({
  CharacterCard card,
  CharacterLaunchRequest request,
});

class CharacterDetailPage extends StatefulWidget {
  const CharacterDetailPage({
    super.key,
    required this.card,
    this.tags,
    this.hasConversation,
    this.onEdit,
  });

  final CharacterCard card;

  /// Source and local tags merged by the library.
  final List<String>? tags;
  final CharacterConversationLookup? hasConversation;

  /// Opens the editor; resolves to the card as saved, or null when unchanged.
  final Future<CharacterCard?> Function(CharacterCard card)? onEdit;

  @override
  State<CharacterDetailPage> createState() => _CharacterDetailPageState();
}

class _CharacterDetailPageState extends State<CharacterDetailPage> {
  late final _viewModel = CharacterDetailViewModel(
    widget.card,
    hasConversation: widget.hasConversation,
  );
  bool _leaving = false;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_viewModel.load());
  }

  @override
  void dispose() {
    _viewModel.dispose();
    super.dispose();
  }

  void _finish(CharacterLaunchRequest request) {
    if (_leaving || _editing) return;
    _leaving = true;
    Navigator.of(context).pop<CharacterDetailResult>(
      (card: _viewModel.card, request: request),
    );
  }

  Future<void> _edit() async {
    final edit = widget.onEdit;
    if (edit == null || _leaving || _editing) return;
    _editing = true;
    try {
      final next = await edit(_viewModel.card);
      if (mounted && next != null) _viewModel.replaceCard(next);
    } finally {
      _editing = false;
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _viewModel,
    builder: (context, _) {
      final s = NyxStrings.of(context);
      final card = _viewModel.card;
      final path = card.portraitPath;
      return NyxPageScaffold(
        title: card.name,
        actions: [
          if (widget.onEdit != null)
            IconButton(
              tooltip: card.source == TestCharacterSource.builtIn
                  ? s.text('创建${card.name}的副本', 'Duplicate ${card.name}')
                  : s.text('编辑${card.name}', 'Edit ${card.name}'),
              onPressed: _edit,
              icon: const Icon(Icons.edit_outlined),
            ),
        ],
        body: Column(
          children: [
            Expanded(
              child: CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: CharacterDetailHeader(
                      card: card,
                      tags: widget.tags ?? card.tags,
                      image: path == null ? null : localImageProvider(path),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    sliver: SliverToBoxAdapter(
                      child: CharacterOpeningList(
                        card: card,
                        openings: _viewModel.openings,
                        selected: _viewModel.selectedOpening,
                        onSelect: _viewModel.selectOpening,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _CharacterDetailActions(
              canResume: _viewModel.canResume,
              onStart: () => _finish(
                CharacterLaunchRequest.newSession(
                  openingIndex: _viewModel.selectedOpening,
                ),
              ),
              onResume: () => _finish(const CharacterLaunchRequest.resume()),
            ),
          ],
        ),
      );
    },
  );
}

class _CharacterDetailActions extends StatelessWidget {
  const _CharacterDetailActions({
    required this.canResume,
    required this.onStart,
    required this.onResume,
  });

  final bool canResume;
  final VoidCallback onStart;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    const size = Size.fromHeight(48);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(top: BorderSide(color: context.nyx.border, width: 0.8)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: Row(
          spacing: 12,
          children: [
            if (canResume)
              Expanded(
                child: OutlinedButton(
                  onPressed: onResume,
                  style: OutlinedButton.styleFrom(minimumSize: size),
                  child: Text(s.text('继续最近对话', 'Resume Recent Chat')),
                ),
              ),
            Expanded(
              child: FilledButton(
                onPressed: onStart,
                style: FilledButton.styleFrom(minimumSize: size),
                child: Text(s.text('开始新对话', 'Start New Chat')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
