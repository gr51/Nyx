// 组装角色详情页：全出血视差立绘头图、编辑部排版资料、开场白选择与悬浮操作条。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/platform/local_image_provider.dart';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_launch_request.dart';
import '../view_models/character_detail_view_model.dart';
import '../widgets/character_detail_header.dart';
import '../widgets/character_opening_list.dart';
import '../widgets/character_portrait.dart';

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
      final theme = Theme.of(context);
      final nyx = context.nyx;
      final card = _viewModel.card;
      final path = card.portraitPath;
      final image = path == null ? null : localImageProvider(path);
      final tags = widget.tags ?? card.tags;
      final screenHeight = MediaQuery.sizeOf(context).height;
      final heroHeight = (screenHeight * 0.48).clamp(320.0, 440.0);

      return Scaffold(
        backgroundColor: nyx.bg,
        body: Stack(
          children: [
            CustomScrollView(
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              slivers: [
                SliverAppBar(
                  expandedHeight: heroHeight,
                  pinned: true,
                  stretch: true,
                  elevation: 0,
                  scrolledUnderElevation: 0,
                  backgroundColor: nyx.bg,
                  leading: Padding(
                    padding: const EdgeInsets.all(8),
                    child: _HeroCircleButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                  ),
                  actions: [
                    if (widget.onEdit != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: _HeroCircleButton(
                          icon: Icons.edit_outlined,
                          tooltip: card.source == TestCharacterSource.builtIn
                              ? s.text('创建${card.name}的副本', 'Duplicate ${card.name}')
                              : s.text('编辑${card.name}', 'Edit ${card.name}'),
                          onPressed: _edit,
                        ),
                      ),
                  ],
                  flexibleSpace: FlexibleSpaceBar(
                    collapseMode: CollapseMode.parallax,
                    stretchModes: const [
                      StretchMode.zoomBackground,
                      StretchMode.fadeTitle,
                    ],
                    background: Stack(
                      fit: StackFit.expand,
                      children: [
                        Hero(
                          tag: 'character-portrait:${card.id}',
                          child: image != null
                              ? Image(
                                  image: image,
                                  fit: BoxFit.cover,
                                  alignment: Alignment.topCenter,
                                  errorBuilder: (_, _, _) =>
                                      _HeroFallback(card: card),
                                )
                              : _HeroFallback(card: card),
                        ),
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: const [0.0, 0.3, 0.65, 1.0],
                                colors: [
                                  Colors.black.withValues(alpha: 0.42),
                                  Colors.transparent,
                                  nyx.bg.withValues(alpha: 0.35),
                                  nyx.bg,
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 20,
                          right: 20,
                          bottom: 18,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (tags.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      for (final tag in tags.take(4))
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withValues(alpha: 0.38),
                                            borderRadius: BorderRadius.circular(999),
                                            border: Border.all(
                                              color: Colors.white.withValues(alpha: 0.24),
                                              width: 0.6,
                                            ),
                                          ),
                                          child: Text(
                                            tag,
                                            style: theme.textTheme.labelSmall?.copyWith(
                                              color: Colors.white.withValues(alpha: 0.94),
                                              fontSize: 11,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              Semantics(
                                header: true,
                                child: Text(
                                  card.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.headlineMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    height: 1.12,
                                    letterSpacing: -0.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: CharacterDetailHeader(
                    card: card,
                    tags: tags,
                    image: image,
                    heroMode: true,
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 132),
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
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _CharacterDetailActions(
                canResume: _viewModel.canResume,
                onStart: () => _finish(
                  CharacterLaunchRequest.newSession(
                    openingIndex: _viewModel.selectedOpening,
                  ),
                ),
                onResume: () => _finish(const CharacterLaunchRequest.resume()),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _HeroCircleButton extends StatelessWidget {
  const _HeroCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.38),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 20, color: Colors.white),
      ),
    );
  }
}

class _HeroFallback extends StatelessWidget {
  const _HeroFallback({required this.card});

  final CharacterCard card;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            color.withValues(alpha: 0.4),
            const Color(0xFF14181F),
          ],
        ),
      ),
      child: Center(
        child: CharacterPortrait(
          name: card.name,
          width: 108,
          height: 108,
          radius: 54,
          showZoomIcon: false,
        ),
      ),
    );
  }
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
    final nyx = context.nyx;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    const size = Size.fromHeight(50);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.28, 0.52, 1.0],
          colors: [
            nyx.bg.withValues(alpha: 0.0),
            nyx.bg.withValues(alpha: 0.88),
            nyx.bg,
            nyx.bg,
          ],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 26, 20, 14 + bottomInset),
        child: Row(
          spacing: 12,
          children: [
            if (canResume)
              Expanded(
                child: OutlinedButton(
                  onPressed: onResume,
                  style: OutlinedButton.styleFrom(
                    minimumSize: size,
                    shape: const StadiumBorder(),
                    backgroundColor: nyx.surface,
                  ),
                  child: Text(s.text('继续最近对话', 'Resume Recent Chat')),
                ),
              ),
            Expanded(
              child: FilledButton(
                onPressed: onStart,
                style: FilledButton.styleFrom(
                  minimumSize: size,
                  shape: const StadiumBorder(),
                ),
                child: Text(s.text('开始新对话', 'Start New Chat')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
