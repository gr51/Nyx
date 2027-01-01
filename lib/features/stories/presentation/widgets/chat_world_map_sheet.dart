// 展示会话级互动地图与人物关系图谱弹窗：跟随系统外观的自由缩放拖拽空间画布、景深节点与有机贝塞尔连线。
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/chat_world_map.dart';
import '../view_models/chat_view_model.dart';

Future<void> showChatWorldMapSheet({
  required BuildContext context,
  required ChatViewModel model,
  required bool Function(String) onTravelPrompt,
}) {
  final inheritedTheme = Theme.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    enableDrag: false,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => Theme(
      data: inheritedTheme,
      child: ChatWorldMapSheet(
        model: model,
        onTravelPrompt: (prompt) {
          if (onTravelPrompt(prompt) && sheetContext.mounted) {
            Navigator.of(sheetContext).pop();
          }
        },
      ),
    ),
  );
}

enum _WorldMapTab { map, relations }

final class _MapPalette {
  const _MapPalette({
    required this.isDark,
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.text,
    required this.muted,
    required this.border,
    required this.accent,
    required this.accentText,
    required this.canvasBg,
    required this.canvasVignette,
    required this.shadowColor,
    required this.errorBg,
    required this.errorText,
  });

  factory _MapPalette.of(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = theme.extension<NyxTheme>();
    final isDark = (nyx?.brightness ?? theme.brightness) == Brightness.dark;
    final bg = nyx?.bg ?? colors.surface;
    final surface = nyx?.surface ?? colors.surfaceContainerLow;
    final surfaceAlt = nyx?.surfaceAlt ?? colors.surfaceContainerHigh;
    final text = nyx?.text ?? colors.onSurface;
    final muted = nyx?.muted ?? colors.onSurfaceVariant;
    final border = nyx?.border ?? colors.outlineVariant;
    final accent = nyx?.accent ?? colors.primary;
    final accentText = nyx?.accentText ?? colors.onPrimary;
    final canvasBg = isDark
        ? Color.lerp(bg, surface, 0.35)!
        : Color.lerp(bg, surface, 0.45)!;
    final canvasVignette = isDark
        ? Color.lerp(bg, Colors.black, 0.25)!
        : Color.lerp(bg, surfaceAlt, 0.52)!;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.46)
        : Color.lerp(text, Colors.black, 0.25)!.withValues(alpha: 0.14);

    return _MapPalette(
      isDark: isDark,
      bg: bg,
      surface: surface,
      surfaceAlt: surfaceAlt,
      text: text,
      muted: muted,
      border: border,
      accent: accent,
      accentText: accentText,
      canvasBg: canvasBg,
      canvasVignette: canvasVignette,
      shadowColor: shadowColor,
      errorBg: colors.errorContainer.withValues(alpha: isDark ? 0.4 : 0.85),
      errorText: colors.onErrorContainer,
    );
  }

  final bool isDark;
  final Color bg;
  final Color surface;
  final Color surfaceAlt;
  final Color text;
  final Color muted;
  final Color border;
  final Color accent;
  final Color accentText;
  final Color canvasBg;
  final Color canvasVignette;
  final Color shadowColor;
  final Color errorBg;
  final Color errorText;

  Color sentimentColor(ChatRelationSentiment sentiment) {
    if (isDark) {
      return switch (sentiment) {
        ChatRelationSentiment.friendly => const Color(0xFF56C9A6),
        ChatRelationSentiment.romantic => const Color(0xFFE989B0),
        ChatRelationSentiment.tense => const Color(0xFFE6AF5C),
        ChatRelationSentiment.hostile => const Color(0xFFE47B7B),
        ChatRelationSentiment.neutral => Color.lerp(muted, accent, 0.35)!,
      };
    }
    return switch (sentiment) {
      ChatRelationSentiment.friendly => const Color(0xFF28886F),
      ChatRelationSentiment.romantic => const Color(0xFFC4557D),
      ChatRelationSentiment.tense => const Color(0xFFB97A22),
      ChatRelationSentiment.hostile => const Color(0xFFC24A4A),
      ChatRelationSentiment.neutral => Color.lerp(muted, accent, 0.32)!,
    };
  }
}

class ChatWorldMapSheet extends StatefulWidget {
  const ChatWorldMapSheet({
    super.key,
    required this.model,
    required this.onTravelPrompt,
  });

  final ChatViewModel model;
  final ValueChanged<String> onTravelPrompt;

  @override
  State<ChatWorldMapSheet> createState() => _ChatWorldMapSheetState();
}

class _ChatWorldMapSheetState extends State<ChatWorldMapSheet>
    with SingleTickerProviderStateMixin {
  _WorldMapTab _tab = _WorldMapTab.map;
  String? _selectedLocationId;
  String? _selectedCharacterId;
  bool _searchOpen = false;
  String _searchQuery = '';
  int _focusNonce = 0;
  String? _focusTargetId;
  final TextEditingController _searchController = TextEditingController();
  late final AnimationController _ambientController;

  @override
  void initState() {
    super.initState();
    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 7),
    )..repeat();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _ambientController.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) {
        _searchQuery = '';
        _searchController.clear();
      }
    });
  }

  void _closeSearch() {
    if (!_searchOpen) return;
    setState(() {
      _searchOpen = false;
      _searchQuery = '';
      _searchController.clear();
    });
  }

  void _selectAndFocusFromSearch(String id) {
    setState(() {
      if (_tab == _WorldMapTab.map) {
        _selectedLocationId = id;
      } else {
        _selectedCharacterId = id;
      }
      _focusTargetId = id;
      _focusNonce++;
      _searchOpen = false;
      _searchQuery = '';
      _searchController.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = NyxStrings.of(context);
    final palette = _MapPalette.of(context);
    final theme = Theme.of(context);

    return ListenableBuilder(
      listenable: Listenable.merge([widget.model, widget.model.worldMap]),
      builder: (context, _) {
        final session = widget.model.currentSession;
        final map = session?.worldMap ?? const ChatWorldMap.empty();
        final scheduler = widget.model.worldMap;
        final running = scheduler.running;
        final error = scheduler.lastError;
        final selectedLocation = _findLocation(map, _selectedLocationId);
        final selectedCharacter = _findCharacter(map, _selectedCharacterId);
        final hasSelection =
            (_tab == _WorldMapTab.map && selectedLocation != null) ||
            (_tab == _WorldMapTab.relations && selectedCharacter != null);

        return FractionallySizedBox(
          heightFactor: 0.92,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.bg,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
              border: Border.all(
                color: palette.border.withValues(alpha: 0.8),
              ),
              boxShadow: [
                BoxShadow(
                  color: palette.shadowColor.withValues(
                    alpha: palette.isDark ? 0.55 : 0.22,
                  ),
                  blurRadius: 28,
                  offset: const Offset(0, -6),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 8),
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: palette.muted.withValues(alpha: 0.28),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
                    child: Row(
                      children: [
                        _TabSwitchPill(
                          palette: palette,
                          tab: _tab,
                          locationCount: map.locations.length,
                          characterCount: map.characters.length,
                          mapLabel: strings.text('地图', 'Map'),
                          peopleLabel: strings.text('人物', 'People'),
                          onChanged: (next) => setState(() {
                            _tab = next;
                            _searchOpen = false;
                            _searchQuery = '';
                            _searchController.clear();
                          }),
                        ),
                        const Spacer(),
                        _SyncControlButton(
                          palette: palette,
                          running: running,
                          enabled: running || scheduler.canSync,
                          label: running
                              ? strings.text('停止', 'Stop')
                              : strings.text('同步', 'Sync'),
                          onTap: running
                              ? scheduler.cancel
                              : (scheduler.canSync
                                    ? () => unawaited(scheduler.syncNow())
                                    : null),
                        ),
                        const SizedBox(width: 6),
                        _SyncModeToggleButton(
                          palette: palette,
                          mode: map.syncMode,
                          label: map.syncMode == ChatWorldMapSyncMode.manual
                              ? strings.text('按需', 'Manual')
                              : strings.text('静默', 'Silent'),
                          tooltip: map.syncMode == ChatWorldMapSyncMode.manual
                              ? strings.text(
                                  '当前按需同步，点击切换为静默',
                                  'Manual sync, tap for silent',
                                )
                              : strings.text(
                                  '当前静默同步，点击切换为按需',
                                  'Silent sync, tap for manual',
                                ),
                          onToggle: () {
                            final next =
                                map.syncMode == ChatWorldMapSyncMode.manual
                                ? ChatWorldMapSyncMode.silent
                                : ChatWorldMapSyncMode.manual;
                            unawaited(scheduler.setSyncMode(next));
                          },
                        ),
                        const SizedBox(width: 6),
                        _CircleIconButton(
                          palette: palette,
                          icon: Icons.close_rounded,
                          tooltip: strings.text('关闭', 'Close'),
                          onTap: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                  ),
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: palette.border.withValues(alpha: 0.55),
                  ),
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: _tab == _WorldMapTab.map
                              ? _LocationGraphCanvas(
                                  palette: palette,
                                  locations: map.locations,
                                  routes: map.routes,
                                  characters: map.characters,
                                  selectedId: _selectedLocationId,
                                  focusTargetId: _focusTargetId,
                                  focusNonce: _focusNonce,
                                  running: running,
                                  ambient: _ambientController,
                                  bottomControlsInset: hasSelection ? 168 : 14,
                                  searchActive: _searchOpen,
                                  onSearchTap: _toggleSearch,
                                  onSelect: (id) => setState(
                                    () => _selectedLocationId =
                                        _selectedLocationId == id ? null : id,
                                  ),
                                  onClearSelection: () {
                                    if (_selectedLocationId != null ||
                                        _searchOpen) {
                                      setState(() {
                                        _selectedLocationId = null;
                                        _searchOpen = false;
                                        _searchQuery = '';
                                        _searchController.clear();
                                      });
                                    }
                                  },
                                  onSyncNow: scheduler.canSync
                                      ? () => unawaited(scheduler.syncNow())
                                      : null,
                                )
                              : _RelationGraphCanvas(
                                  palette: palette,
                                  characters: map.characters,
                                  relations: map.relations,
                                  locations: map.locations,
                                  selectedId: _selectedCharacterId,
                                  focusTargetId: _focusTargetId,
                                  focusNonce: _focusNonce,
                                  running: running,
                                  ambient: _ambientController,
                                  bottomControlsInset: hasSelection ? 236 : 14,
                                  searchActive: _searchOpen,
                                  onSearchTap: _toggleSearch,
                                  onSelect: (id) => setState(
                                    () => _selectedCharacterId =
                                        _selectedCharacterId == id ? null : id,
                                  ),
                                  onClearSelection: () {
                                    if (_selectedCharacterId != null ||
                                        _searchOpen) {
                                      setState(() {
                                        _selectedCharacterId = null;
                                        _searchOpen = false;
                                        _searchQuery = '';
                                        _searchController.clear();
                                      });
                                    }
                                  },
                                  onSyncNow: scheduler.canSync
                                      ? () => unawaited(scheduler.syncNow())
                                      : null,
                                ),
                        ),
                        if (error != null && error.isNotEmpty)
                          Positioned(
                            top: 12,
                            left: 14,
                            right: 14,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: palette.errorBg,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: palette.errorText.withValues(
                                    alpha: 0.25,
                                  ),
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                child: Text(
                                  error,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: palette.errorText,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (_searchOpen)
                          Positioned(
                            top: error != null && error.isNotEmpty ? 58 : 12,
                            left: 14,
                            right: 14,
                            child: _MapNodeSearchPanel(
                              palette: palette,
                              controller: _searchController,
                              query: _searchQuery,
                              hintText: _tab == _WorldMapTab.map
                                  ? strings.text(
                                      '搜索地点定位…',
                                      'Search locations…',
                                    )
                                  : strings.text(
                                      '搜索人物定位…',
                                      'Search characters…',
                                    ),
                              emptyText: strings.text(
                                '没有匹配项',
                                'No matching items',
                              ),
                              items: _tab == _WorldMapTab.map
                                  ? [
                                      for (final loc in map.locations)
                                        _SearchEntry(
                                          id: loc.id,
                                          title: loc.name,
                                          subtitle: loc.summary,
                                          badge: loc.isCurrent
                                              ? strings.text('当前', 'Here')
                                              : loc.tags.firstOrNull,
                                        ),
                                    ]
                                  : [
                                      for (final ch in map.characters)
                                        _SearchEntry(
                                          id: ch.id,
                                          title: ch.name,
                                          subtitle: ch.role.isNotEmpty
                                              ? ch.role
                                              : (ch.attitude.isNotEmpty
                                                    ? ch.attitude
                                                    : ch.summary),
                                          badge: ch.isPlayer
                                              ? strings.text('主角', 'You')
                                              : _locationNameFor(
                                                  map.locations,
                                                  ch.locationId,
                                                ),
                                        ),
                                    ],
                              onQueryChanged: (next) =>
                                  setState(() => _searchQuery = next),
                              onSelect: _selectAndFocusFromSearch,
                              onClose: _closeSearch,
                            ),
                          ),
                        if (_tab == _WorldMapTab.map &&
                            selectedLocation != null)
                          Positioned(
                            left: 14,
                            right: 14,
                            bottom: 14,
                            child: _LocationDetailCard(
                              palette: palette,
                              location: selectedLocation,
                              charactersHere: [
                                for (final character in map.characters)
                                  if (character.locationId ==
                                      selectedLocation.id)
                                    character,
                              ],
                              onTravel: selectedLocation.isCurrent
                                  ? null
                                  : () => widget.onTravelPrompt(
                                      '我决定动身前往「${selectedLocation.name}」。',
                                    ),
                              travelEnabled: widget.model.canSend,
                              onClose: () =>
                                  setState(() => _selectedLocationId = null),
                            ),
                          )
                        else if (_tab == _WorldMapTab.relations &&
                            selectedCharacter != null)
                          Positioned(
                            left: 14,
                            right: 14,
                            bottom: 14,
                            child: _CharacterDetailCard(
                              palette: palette,
                              character: selectedCharacter,
                              locationName: _locationNameFor(
                                map.locations,
                                selectedCharacter.locationId,
                              ),
                              relations: [
                                for (final relation in map.relations)
                                  if (relation.fromId == selectedCharacter.id ||
                                      relation.toId == selectedCharacter.id)
                                    relation,
                              ],
                              allCharacters: map.characters,
                              onClose: () =>
                                  setState(() => _selectedCharacterId = null),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static ChatMapLocation? _findLocation(ChatWorldMap map, String? id) {
    if (id == null) return null;
    for (final item in map.locations) {
      if (item.id == id) return item;
    }
    return null;
  }

  static ChatMapCharacter? _findCharacter(ChatWorldMap map, String? id) {
    if (id == null) return null;
    for (final item in map.characters) {
      if (item.id == id) return item;
    }
    return null;
  }

  static String? _locationNameFor(
    List<ChatMapLocation> locations,
    String? id,
  ) {
    if (id == null) return null;
    for (final item in locations) {
      if (item.id == id) return item.name;
    }
    return null;
  }
}

class _TabSwitchPill extends StatelessWidget {
  const _TabSwitchPill({
    required this.palette,
    required this.tab,
    required this.locationCount,
    required this.characterCount,
    required this.mapLabel,
    required this.peopleLabel,
    required this.onChanged,
  });

  final _MapPalette palette;
  final _WorldMapTab tab;
  final int locationCount;
  final int characterCount;
  final String mapLabel;
  final String peopleLabel;
  final ValueChanged<_WorldMapTab> onChanged;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surfaceAlt.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: palette.border.withValues(alpha: 0.7),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildSegment(
              selected: tab == _WorldMapTab.map,
              icon: Icons.explore_outlined,
              label: locationCount > 0 ? '$mapLabel $locationCount' : mapLabel,
              onTap: () => onChanged(_WorldMapTab.map),
            ),
            _buildSegment(
              selected: tab == _WorldMapTab.relations,
              icon: Icons.hub_outlined,
              label: characterCount > 0
                  ? '$peopleLabel $characterCount'
                  : peopleLabel,
              onTap: () => onChanged(_WorldMapTab.relations),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSegment({
    required bool selected,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? palette.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: palette.shadowColor.withValues(
                      alpha: palette.isDark ? 0.35 : 0.12,
                    ),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: selected ? palette.accent : palette.muted,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? palette.text : palette.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SyncControlButton extends StatelessWidget {
  const _SyncControlButton({
    required this.palette,
    required this.running,
    required this.enabled,
    required this.label,
    required this.onTap,
  });

  final _MapPalette palette;
  final bool running;
  final bool enabled;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bgColor = running
        ? palette.accent.withValues(alpha: 0.14)
        : (enabled
              ? palette.surface
              : palette.surfaceAlt.withValues(alpha: 0.5));
    final fgColor = running
        ? palette.accent
        : (enabled ? palette.text : palette.muted.withValues(alpha: 0.5));

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: running
                  ? palette.accent.withValues(alpha: 0.5)
                  : palette.border.withValues(alpha: 0.8),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (running)
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: palette.accent,
                  ),
                )
              else
                Icon(Icons.sync_rounded, size: 14, color: fgColor),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: fgColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SyncModeToggleButton extends StatelessWidget {
  const _SyncModeToggleButton({
    required this.palette,
    required this.mode,
    required this.label,
    required this.tooltip,
    required this.onToggle,
  });

  final _MapPalette palette;
  final ChatWorldMapSyncMode mode;
  final String label;
  final String tooltip;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final silent = mode == ChatWorldMapSyncMode.silent;
    final bgColor = silent
        ? palette.accent.withValues(alpha: 0.14)
        : palette.surface;
    final fgColor = silent ? palette.accent : palette.muted;

    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onToggle,
          borderRadius: BorderRadius.circular(999),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: silent
                    ? palette.accent.withValues(alpha: 0.5)
                    : palette.border.withValues(alpha: 0.8),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  silent
                      ? Icons.auto_mode_rounded
                      : Icons.touch_app_outlined,
                  size: 13.5,
                  color: fgColor,
                ),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: fgColor,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CircleIconButton extends StatelessWidget {
  const _CircleIconButton({
    required this.palette,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final _MapPalette palette;
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: palette.surface.withValues(alpha: 0.92),
              border: Border.all(color: palette.border.withValues(alpha: 0.8)),
            ),
            child: Icon(icon, size: 17, color: palette.muted),
          ),
        ),
      ),
    );
  }
}

final class _SearchEntry {
  const _SearchEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    this.badge,
  });

  final String id;
  final String title;
  final String subtitle;
  final String? badge;
}

class _MapNodeSearchPanel extends StatelessWidget {
  const _MapNodeSearchPanel({
    required this.palette,
    required this.controller,
    required this.query,
    required this.hintText,
    required this.emptyText,
    required this.items,
    required this.onQueryChanged,
    required this.onSelect,
    required this.onClose,
  });

  final _MapPalette palette;
  final TextEditingController controller;
  final String query;
  final String hintText;
  final String emptyText;
  final List<_SearchEntry> items;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<String> onSelect;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final normalized = query.trim().toLowerCase();
    final filtered = normalized.isEmpty
        ? items
        : [
            for (final item in items)
              if (item.title.toLowerCase().contains(normalized) ||
                  item.subtitle.toLowerCase().contains(normalized) ||
                  (item.badge?.toLowerCase().contains(normalized) ?? false))
                item,
          ];

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface.withValues(alpha: palette.isDark ? 0.94 : 0.97),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.border.withValues(alpha: 0.85)),
        boxShadow: [
          BoxShadow(
            color: palette.shadowColor.withValues(
              alpha: palette.isDark ? 0.42 : 0.14,
            ),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.search_rounded, size: 17, color: palette.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: controller,
                    autofocus: true,
                    onChanged: onQueryChanged,
                    style: TextStyle(fontSize: 13.5, color: palette.text),
                    decoration: InputDecoration(
                      hintText: hintText,
                      hintStyle: TextStyle(fontSize: 13, color: palette.muted),
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 6),
                    ),
                  ),
                ),
                IconButton(
                  onPressed: onClose,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: palette.muted,
                  ),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 28,
                    minHeight: 28,
                  ),
                ),
              ],
            ),
            Divider(
              height: 8,
              thickness: 1,
              color: palette.border.withValues(alpha: 0.55),
            ),
            if (filtered.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Center(
                  child: Text(
                    emptyText,
                    style: TextStyle(fontSize: 12.5, color: palette.muted),
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 210),
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(top: 2),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    thickness: 1,
                    color: palette.border.withValues(alpha: 0.3),
                  ),
                  itemBuilder: (context, index) {
                    final item = filtered[index];
                    return InkWell(
                      onTap: () => onSelect(item.id),
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    item.title,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: palette.text,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (item.subtitle.trim().isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      item.subtitle.trim(),
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: palette.muted,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            if (item.badge != null &&
                                item.badge!.trim().isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.accent.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  item.badge!.trim(),
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: palette.accent,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

final class _NodeLayout {
  const _NodeLayout({
    required this.center,
    required this.depthLayer,
    required this.radius,
    required this.opacity,
  });

  final Offset center;
  final int depthLayer;
  final double radius;
  final double opacity;

  _NodeLayout withCenter(Offset nextCenter) => _NodeLayout(
    center: nextCenter,
    depthLayer: depthLayer,
    radius: radius,
    opacity: opacity,
  );
}

class _LocationGraphCanvas extends StatefulWidget {
  const _LocationGraphCanvas({
    required this.palette,
    required this.locations,
    required this.routes,
    required this.characters,
    required this.selectedId,
    required this.focusTargetId,
    required this.focusNonce,
    required this.running,
    required this.ambient,
    required this.bottomControlsInset,
    required this.searchActive,
    required this.onSearchTap,
    required this.onSelect,
    required this.onClearSelection,
    required this.onSyncNow,
  });

  final _MapPalette palette;
  final List<ChatMapLocation> locations;
  final List<ChatMapRoute> routes;
  final List<ChatMapCharacter> characters;
  final String? selectedId;
  final String? focusTargetId;
  final int focusNonce;
  final bool running;
  final Animation<double> ambient;
  final double bottomControlsInset;
  final bool searchActive;
  final VoidCallback onSearchTap;
  final ValueChanged<String> onSelect;
  final VoidCallback onClearSelection;
  final VoidCallback? onSyncNow;

  @override
  State<_LocationGraphCanvas> createState() => _LocationGraphCanvasState();
}

class _LocationGraphCanvasState extends State<_LocationGraphCanvas> {
  static const double _canvasWidth = 900;
  static const double _canvasHeight = 1220;

  final Map<String, Offset> _dragOverrides = {};
  double _currentScale = 1.0;

  @override
  void didUpdateWidget(covariant _LocationGraphCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    final validIds = {for (final loc in widget.locations) loc.id};
    _dragOverrides.removeWhere((key, _) => !validIds.contains(key));
  }

  void _dragNode(String id, Offset delta, Offset baseCenter) {
    final current = _dragOverrides[id] ?? baseCenter;
    final next = Offset(
      (current.dx + delta.dx / _currentScale).clamp(90.0, _canvasWidth - 90.0),
      (current.dy + delta.dy / _currentScale).clamp(90.0, _canvasHeight - 90.0),
    );
    setState(() => _dragOverrides[id] = next);
  }

  @override
  Widget build(BuildContext context) {
    final strings = NyxStrings.of(context);
    if (widget.locations.isEmpty) {
      return _EmptyGraphPlaceholder(
        palette: widget.palette,
        icon: Icons.explore_outlined,
        title: strings.text('还没有生成世界地图', 'No world map yet'),
        subtitle: strings.text(
          '点击右上角“同步”，从当前会话或记忆中梳理地点与路径。',
          'Tap Sync to build locations and routes from this session.',
        ),
        running: widget.running,
        onSyncNow: widget.onSyncNow,
      );
    }

    final centerId = widget.locations
        .where((item) => item.isCurrent)
        .map((item) => item.id)
        .firstOrNull;

    final weights = <String, double>{};
    for (final location in widget.locations) {
      double score = location.isCurrent ? 6.0 : 0.0;
      for (final route in widget.routes) {
        if (route.fromId == location.id || route.toId == location.id) {
          score += 1.4;
          if (centerId != null &&
              (route.fromId == centerId || route.toId == centerId)) {
            score += 2.2;
          }
        }
      }
      score +=
          widget.characters
              .where((character) => character.locationId == location.id)
              .length *
          0.9;
      weights[location.id] = score;
    }

    final baseLayouts = _layoutSpatialNodes(
      ids: [for (final location in widget.locations) location.id],
      centerId: centerId,
      weights: weights,
      width: _canvasWidth,
      height: _canvasHeight,
    );
    final layouts = <String, _NodeLayout>{
      for (final entry in baseLayouts.entries)
        entry.key: _dragOverrides.containsKey(entry.key)
            ? entry.value.withCenter(_dragOverrides[entry.key]!)
            : entry.value,
    };

    final connectedToSelected = <String>{};
    if (widget.selectedId != null) {
      connectedToSelected.add(widget.selectedId!);
      for (final route in widget.routes) {
        if (route.fromId == widget.selectedId) {
          connectedToSelected.add(route.toId);
        } else if (route.toId == widget.selectedId) {
          connectedToSelected.add(route.fromId);
        }
      }
    }

    final orderedLocations = [...widget.locations]
      ..sort((first, second) {
        final firstSelected = first.id == widget.selectedId ? 1 : 0;
        final secondSelected = second.id == widget.selectedId ? 1 : 0;
        if (firstSelected != secondSelected) {
          return firstSelected.compareTo(secondSelected);
        }
        return layouts[second.id]!.depthLayer.compareTo(
          layouts[first.id]!.depthLayer,
        );
      });

    final nodeRects = <Rect>[
      for (final location in widget.locations)
        if (layouts.containsKey(location.id))
          Rect.fromCenter(
            center: layouts[location.id]!.center + const Offset(0, 14),
            width: layouts[location.id]!.radius * 2 + 54,
            height: layouts[location.id]!.radius * 2 + 38,
          ),
    ];

    final edges = <_GraphEdge>[
      for (final route in widget.routes)
        if (layouts.containsKey(route.fromId) &&
            layouts.containsKey(route.toId))
          _GraphEdge(
            fromId: route.fromId,
            toId: route.toId,
            from: layouts[route.fromId]!.center,
            to: layouts[route.toId]!.center,
            fromRadius: layouts[route.fromId]!.radius + 6,
            toRadius: layouts[route.toId]!.radius + 6,
            label: route.label,
            color:
                route.fromId == centerId ||
                    route.toId == centerId ||
                    route.fromId == widget.selectedId ||
                    route.toId == widget.selectedId
                ? widget.palette.accent
                : widget.palette.muted,
            strength: (route.fromId == centerId || route.toId == centerId)
                ? 0.85
                : 0.45,
            highlighted:
                widget.selectedId != null &&
                (route.fromId == widget.selectedId ||
                    route.toId == widget.selectedId),
            dimmed:
                widget.selectedId != null &&
                route.fromId != widget.selectedId &&
                route.toId != widget.selectedId,
          ),
    ];

    final contentBounds = _computeBounds(layouts.values);
    final focusPoint = widget.focusTargetId != null
        ? layouts[widget.focusTargetId]?.center
        : null;

    return _FreeSpatialViewport(
      palette: widget.palette,
      canvasWidth: _canvasWidth,
      canvasHeight: _canvasHeight,
      contentBounds: contentBounds,
      bottomControlsInset: widget.bottomControlsInset,
      hasCustomOffsets: _dragOverrides.isNotEmpty,
      focusPoint: focusPoint,
      focusNonce: widget.focusNonce,
      searchActive: widget.searchActive,
      onSearchTap: widget.onSearchTap,
      onScaleChanged: (scale) => _currentScale = scale,
      onBackgroundTap: widget.onClearSelection,
      onResetLayout: () => setState(() => _dragOverrides.clear()),
      child: SizedBox(
        width: _canvasWidth,
        height: _canvasHeight,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _SpatialBackdropPainter(
                  palette: widget.palette,
                  center: const Offset(_canvasWidth / 2, _canvasHeight / 2),
                  ringRadii: const [
                    Size(172, 228),
                    Size(276, 356),
                  ],
                  ambient: widget.ambient,
                ),
              ),
            ),
            Positioned.fill(
              child: CustomPaint(
                painter: _SpatialEdgePainter(
                  palette: widget.palette,
                  edges: edges,
                  canvasCenter: const Offset(
                    _canvasWidth / 2,
                    _canvasHeight / 2,
                  ),
                  nodeRects: nodeRects,
                  ambient: widget.ambient,
                ),
              ),
            ),
            for (final location in orderedLocations)
              Builder(
                builder: (context) {
                  final layout = layouts[location.id]!;
                  final isSelected = location.id == widget.selectedId;
                  final dimmed =
                      widget.selectedId != null &&
                      !connectedToSelected.contains(location.id);
                  final tokenWidth = math.max(122.0, layout.radius * 2 + 56);
                  final tokenHeight = layout.radius * 2 + 54;
                  return Positioned(
                    left: layout.center.dx - tokenWidth / 2,
                    top: layout.center.dy - layout.radius - 12,
                    width: tokenWidth,
                    height: tokenHeight,
                    child: _SpatialLocationNode(
                      palette: widget.palette,
                      location: location,
                      peopleCount: widget.characters
                          .where(
                            (character) => character.locationId == location.id,
                          )
                          .length,
                      layout: layout,
                      selected: isSelected,
                      dimmed: dimmed,
                      ambient: widget.ambient,
                      onTap: () => widget.onSelect(location.id),
                      onDragDelta: (delta) =>
                          _dragNode(location.id, delta, layout.center),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _RelationGraphCanvas extends StatefulWidget {
  const _RelationGraphCanvas({
    required this.palette,
    required this.characters,
    required this.relations,
    required this.locations,
    required this.selectedId,
    required this.focusTargetId,
    required this.focusNonce,
    required this.running,
    required this.ambient,
    required this.bottomControlsInset,
    required this.searchActive,
    required this.onSearchTap,
    required this.onSelect,
    required this.onClearSelection,
    required this.onSyncNow,
  });

  final _MapPalette palette;
  final List<ChatMapCharacter> characters;
  final List<ChatMapRelation> relations;
  final List<ChatMapLocation> locations;
  final String? selectedId;
  final String? focusTargetId;
  final int focusNonce;
  final bool running;
  final Animation<double> ambient;
  final double bottomControlsInset;
  final bool searchActive;
  final VoidCallback onSearchTap;
  final ValueChanged<String> onSelect;
  final VoidCallback onClearSelection;
  final VoidCallback? onSyncNow;

  @override
  State<_RelationGraphCanvas> createState() => _RelationGraphCanvasState();
}

class _RelationGraphCanvasState extends State<_RelationGraphCanvas> {
  static const double _canvasWidth = 900;
  static const double _canvasHeight = 1220;

  final Map<String, Offset> _dragOverrides = {};
  double _currentScale = 1.0;

  @override
  void didUpdateWidget(covariant _RelationGraphCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    final validIds = {for (final character in widget.characters) character.id};
    _dragOverrides.removeWhere((key, _) => !validIds.contains(key));
  }

  void _dragNode(String id, Offset delta, Offset baseCenter) {
    final current = _dragOverrides[id] ?? baseCenter;
    final next = Offset(
      (current.dx + delta.dx / _currentScale).clamp(90.0, _canvasWidth - 90.0),
      (current.dy + delta.dy / _currentScale).clamp(90.0, _canvasHeight - 90.0),
    );
    setState(() => _dragOverrides[id] = next);
  }

  @override
  Widget build(BuildContext context) {
    final strings = NyxStrings.of(context);
    if (widget.characters.isEmpty) {
      return _EmptyGraphPlaceholder(
        palette: widget.palette,
        icon: Icons.hub_outlined,
        title: strings.text('还没有人物关系图谱', 'No character relations yet'),
        subtitle: strings.text(
          '点击右上角“同步”，梳理当前会话中的人物与彼此关系。',
          'Tap Sync to map key characters and their relationships.',
        ),
        running: widget.running,
        onSyncNow: widget.onSyncNow,
      );
    }

    final centerId = widget.characters
        .where((item) => item.isPlayer)
        .map((item) => item.id)
        .firstOrNull;

    final weights = <String, double>{};
    final primarySentiment = <String, ChatRelationSentiment>{};
    for (final character in widget.characters) {
      double score = character.isPlayer ? 8.0 : 0.0;
      for (final relation in widget.relations) {
        if (relation.fromId != character.id && relation.toId != character.id) {
          continue;
        }
        final involvesCenter =
            centerId != null &&
            (relation.fromId == centerId || relation.toId == centerId);
        score +=
            (involvesCenter ? 2.4 : 1.0) +
            _sentimentWeight(relation.sentiment);
        if (involvesCenter || !primarySentiment.containsKey(character.id)) {
          primarySentiment[character.id] = relation.sentiment;
        }
      }
      weights[character.id] = score;
    }

    final baseLayouts = _layoutSpatialNodes(
      ids: [for (final character in widget.characters) character.id],
      centerId: centerId,
      weights: weights,
      width: _canvasWidth,
      height: _canvasHeight,
    );
    final layouts = <String, _NodeLayout>{
      for (final entry in baseLayouts.entries)
        entry.key: _dragOverrides.containsKey(entry.key)
            ? entry.value.withCenter(_dragOverrides[entry.key]!)
            : entry.value,
    };

    final connectedToSelected = <String>{};
    if (widget.selectedId != null) {
      connectedToSelected.add(widget.selectedId!);
      for (final relation in widget.relations) {
        if (relation.fromId == widget.selectedId) {
          connectedToSelected.add(relation.toId);
        } else if (relation.toId == widget.selectedId) {
          connectedToSelected.add(relation.fromId);
        }
      }
    }

    final orderedCharacters = [...widget.characters]
      ..sort((first, second) {
        final firstSelected = first.id == widget.selectedId ? 1 : 0;
        final secondSelected = second.id == widget.selectedId ? 1 : 0;
        if (firstSelected != secondSelected) {
          return firstSelected.compareTo(secondSelected);
        }
        return layouts[second.id]!.depthLayer.compareTo(
          layouts[first.id]!.depthLayer,
        );
      });

    final nodeRects = <Rect>[
      for (final character in widget.characters)
        if (layouts.containsKey(character.id))
          Rect.fromCenter(
            center: layouts[character.id]!.center + const Offset(0, 14),
            width: layouts[character.id]!.radius * 2 + 54,
            height: layouts[character.id]!.radius * 2 + 40,
          ),
    ];

    final edges = <_GraphEdge>[
      for (final relation in widget.relations)
        if (layouts.containsKey(relation.fromId) &&
            layouts.containsKey(relation.toId))
          _GraphEdge(
            fromId: relation.fromId,
            toId: relation.toId,
            from: layouts[relation.fromId]!.center,
            to: layouts[relation.toId]!.center,
            fromRadius: layouts[relation.fromId]!.radius + 6,
            toRadius: layouts[relation.toId]!.radius + 6,
            label: relation.label,
            color: widget.palette.sentimentColor(relation.sentiment),
            strength: (_sentimentWeight(relation.sentiment) / 2.6).clamp(
              0.35,
              1.0,
            ),
            highlighted:
                widget.selectedId != null &&
                (relation.fromId == widget.selectedId ||
                    relation.toId == widget.selectedId),
            dimmed:
                widget.selectedId != null &&
                relation.fromId != widget.selectedId &&
                relation.toId != widget.selectedId,
          ),
    ];

    final contentBounds = _computeBounds(layouts.values);
    final focusPoint = widget.focusTargetId != null
        ? layouts[widget.focusTargetId]?.center
        : null;

    return _FreeSpatialViewport(
      palette: widget.palette,
      canvasWidth: _canvasWidth,
      canvasHeight: _canvasHeight,
      contentBounds: contentBounds,
      bottomControlsInset: widget.bottomControlsInset,
      hasCustomOffsets: _dragOverrides.isNotEmpty,
      focusPoint: focusPoint,
      focusNonce: widget.focusNonce,
      searchActive: widget.searchActive,
      onSearchTap: widget.onSearchTap,
      onScaleChanged: (scale) => _currentScale = scale,
      onBackgroundTap: widget.onClearSelection,
      onResetLayout: () => setState(() => _dragOverrides.clear()),
      child: SizedBox(
        width: _canvasWidth,
        height: _canvasHeight,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _SpatialBackdropPainter(
                  palette: widget.palette,
                  center: const Offset(_canvasWidth / 2, _canvasHeight / 2),
                  ringRadii: const [
                    Size(172, 228),
                    Size(276, 356),
                  ],
                  ambient: widget.ambient,
                ),
              ),
            ),
            Positioned.fill(
              child: CustomPaint(
                painter: _SpatialEdgePainter(
                  palette: widget.palette,
                  edges: edges,
                  canvasCenter: const Offset(
                    _canvasWidth / 2,
                    _canvasHeight / 2,
                  ),
                  nodeRects: nodeRects,
                  ambient: widget.ambient,
                ),
              ),
            ),
            for (final character in orderedCharacters)
              Builder(
                builder: (context) {
                  final layout = layouts[character.id]!;
                  final isSelected = character.id == widget.selectedId;
                  final dimmed =
                      widget.selectedId != null &&
                      !connectedToSelected.contains(character.id);
                  final sentiment =
                      primarySentiment[character.id] ??
                      ChatRelationSentiment.neutral;
                  final tokenWidth = math.max(120.0, layout.radius * 2 + 56);
                  final tokenHeight = layout.radius * 2 + 54;
                  return Positioned(
                    left: layout.center.dx - tokenWidth / 2,
                    top: layout.center.dy - layout.radius - 12,
                    width: tokenWidth,
                    height: tokenHeight,
                    child: _SpatialCharacterNode(
                      palette: widget.palette,
                      character: character,
                      sentiment: sentiment,
                      layout: layout,
                      selected: isSelected,
                      dimmed: dimmed,
                      ambient: widget.ambient,
                      onTap: () => widget.onSelect(character.id),
                      onDragDelta: (delta) =>
                          _dragNode(character.id, delta, layout.center),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _SpatialLocationNode extends StatelessWidget {
  const _SpatialLocationNode({
    required this.palette,
    required this.location,
    required this.peopleCount,
    required this.layout,
    required this.selected,
    required this.dimmed,
    required this.ambient,
    required this.onTap,
    required this.onDragDelta,
  });

  final _MapPalette palette;
  final ChatMapLocation location;
  final int peopleCount;
  final _NodeLayout layout;
  final bool selected;
  final bool dimmed;
  final Animation<double> ambient;
  final VoidCallback onTap;
  final ValueChanged<Offset> onDragDelta;

  @override
  Widget build(BuildContext context) {
    final isCore = location.isCurrent;
    final accentColor = isCore || selected ? palette.accent : palette.muted;
    final effectiveOpacity = dimmed
        ? 0.25
        : (selected || isCore ? 1.0 : layout.opacity);
    final orbDiameter = layout.radius * 2;
    final elevationBlur = switch (layout.depthLayer) {
      0 => 20.0,
      1 => 13.0,
      _ => 7.0,
    };

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 180),
      opacity: effectiveOpacity,
      child: GestureDetector(
        onTap: onTap,
        onPanUpdate: (details) => onDragDelta(details.delta),
        behavior: HitTestBehavior.translucent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: orbDiameter + 24,
              height: orbDiameter + 24,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  if (isCore || selected)
                    AnimatedBuilder(
                      animation: ambient,
                      builder: (context, _) {
                        final pulse =
                            0.5 + 0.5 * math.sin(ambient.value * 2 * math.pi);
                        final haloSize = orbDiameter + 10 + pulse * 10;
                        final haloAlpha =
                            (palette.isDark ? 0.11 : 0.08) + pulse * 0.09;
                        return Container(
                          width: haloSize,
                          height: haloSize,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: palette.accent.withValues(alpha: haloAlpha),
                            border: Border.all(
                              color: palette.accent.withValues(
                                alpha: 0.16 + pulse * 0.18,
                              ),
                              width: 1,
                            ),
                          ),
                        );
                      },
                    ),
                  AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: orbDiameter,
                  height: orbDiameter,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isCore ? palette.accent : palette.surface,
                    border: Border.all(
                      color: selected
                          ? palette.accent
                          : (isCore
                                ? palette.accent
                                : palette.border.withValues(alpha: 0.95)),
                      width: selected ? 2.2 : (isCore ? 2.0 : 1.3),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: palette.shadowColor.withValues(
                          alpha: selected || isCore
                              ? (palette.isDark ? 0.5 : 0.22)
                              : (palette.isDark ? 0.34 : 0.12),
                        ),
                        blurRadius: selected ? 22 : elevationBlur,
                        offset: Offset(0, layout.depthLayer == 0 ? 8 : 5),
                      ),
                    ],
                  ),
                  child: Icon(
                    isCore ? Icons.my_location_rounded : Icons.place_outlined,
                    size: layout.depthLayer == 0 ? 22 : 18,
                    color: isCore ? palette.accentText : accentColor,
                  ),
                ),
                if (peopleCount > 0)
                  Positioned(
                    right: 6,
                    top: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: palette.border.withValues(alpha: 0.9),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: palette.shadowColor.withValues(alpha: 0.14),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.person_rounded,
                            size: 9.5,
                            color: palette.accent,
                          ),
                          const SizedBox(width: 1),
                          Text(
                            '$peopleCount',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: palette.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            ),
            const SizedBox(height: 2),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: palette.surface.withValues(
                  alpha: palette.isDark ? 0.86 : 0.92,
                ),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: selected || isCore
                      ? palette.accent.withValues(alpha: 0.45)
                      : palette.border.withValues(alpha: 0.65),
                ),
              ),
              child: Text(
                location.name,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: layout.depthLayer == 0
                      ? 12.2
                      : (layout.depthLayer == 1 ? 11.4 : 10.6),
                  fontWeight: isCore || selected
                      ? FontWeight.w700
                      : FontWeight.w600,
                  color: palette.text,
                  height: 1.15,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpatialCharacterNode extends StatelessWidget {
  const _SpatialCharacterNode({
    required this.palette,
    required this.character,
    required this.sentiment,
    required this.layout,
    required this.selected,
    required this.dimmed,
    required this.ambient,
    required this.onTap,
    required this.onDragDelta,
  });

  final _MapPalette palette;
  final ChatMapCharacter character;
  final ChatRelationSentiment sentiment;
  final _NodeLayout layout;
  final bool selected;
  final bool dimmed;
  final Animation<double> ambient;
  final VoidCallback onTap;
  final ValueChanged<Offset> onDragDelta;

  @override
  Widget build(BuildContext context) {
    final isCore = character.isPlayer;
    final tint = isCore
        ? palette.accent
        : palette.sentimentColor(sentiment);
    final effectiveOpacity = dimmed
        ? 0.25
        : (selected || isCore ? 1.0 : layout.opacity);
    final orbDiameter = layout.radius * 2;
    final initial = character.name.trim().isNotEmpty
        ? character.name.trim().substring(0, 1)
        : '?';
    final elevationBlur = switch (layout.depthLayer) {
      0 => 20.0,
      1 => 13.0,
      _ => 7.0,
    };

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 180),
      opacity: effectiveOpacity,
      child: GestureDetector(
        onTap: onTap,
        onPanUpdate: (details) => onDragDelta(details.delta),
        behavior: HitTestBehavior.translucent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: orbDiameter + 24,
              height: orbDiameter + 24,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  if (isCore || selected)
                    AnimatedBuilder(
                      animation: ambient,
                      builder: (context, _) {
                        final pulse =
                            0.5 + 0.5 * math.sin(ambient.value * 2 * math.pi);
                        final haloSize = orbDiameter + 10 + pulse * 10;
                        final haloAlpha =
                            (palette.isDark ? 0.12 : 0.08) + pulse * 0.09;
                        return Container(
                          width: haloSize,
                          height: haloSize,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: tint.withValues(alpha: haloAlpha),
                            border: Border.all(
                              color: tint.withValues(
                                alpha: 0.18 + pulse * 0.18,
                              ),
                              width: 1,
                            ),
                          ),
                        );
                      },
                    ),
                  AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: orbDiameter,
                  height: orbDiameter,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isCore
                        ? palette.accent
                        : Color.lerp(palette.surface, tint, 0.12),
                    border: Border.all(
                      color: selected
                          ? palette.accent
                          : (isCore
                                ? palette.accent
                                : tint.withValues(alpha: 0.72)),
                      width: selected ? 2.2 : (isCore ? 2.0 : 1.5),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: palette.shadowColor.withValues(
                          alpha: selected || isCore
                              ? (palette.isDark ? 0.5 : 0.22)
                              : (palette.isDark ? 0.34 : 0.12),
                        ),
                        blurRadius: selected ? 22 : elevationBlur,
                        offset: Offset(0, layout.depthLayer == 0 ? 8 : 5),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    initial,
                    style: TextStyle(
                      fontSize: layout.depthLayer == 0
                          ? 19
                          : (layout.depthLayer == 1 ? 15.5 : 13.5),
                      fontWeight: FontWeight.w700,
                      color: isCore ? palette.accentText : tint,
                    ),
                  ),
                ),
              ],
            ),
            ),
            const SizedBox(height: 2),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: palette.surface.withValues(
                  alpha: palette.isDark ? 0.86 : 0.92,
                ),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: selected || isCore
                      ? tint.withValues(alpha: 0.5)
                      : palette.border.withValues(alpha: 0.65),
                ),
              ),
              child: Text(
                character.name,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: layout.depthLayer == 0
                      ? 12.2
                      : (layout.depthLayer == 1 ? 11.4 : 10.6),
                  fontWeight: isCore || selected
                      ? FontWeight.w700
                      : FontWeight.w600,
                  color: palette.text,
                  height: 1.15,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LocationDetailCard extends StatelessWidget {
  const _LocationDetailCard({
    required this.palette,
    required this.location,
    required this.charactersHere,
    required this.onTravel,
    required this.travelEnabled,
    required this.onClose,
  });

  final _MapPalette palette;
  final ChatMapLocation location;
  final List<ChatMapCharacter> charactersHere;
  final VoidCallback? onTravel;
  final bool travelEnabled;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final strings = NyxStrings.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface.withValues(alpha: palette.isDark ? 0.94 : 0.97),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.border),
        boxShadow: [
          BoxShadow(
            color: palette.shadowColor.withValues(
              alpha: palette.isDark ? 0.45 : 0.16,
            ),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  location.isCurrent
                      ? Icons.my_location_rounded
                      : Icons.place_outlined,
                  size: 16,
                  color: palette.accent,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    location.name,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: palette.text,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (location.isCurrent)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: palette.accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      strings.text('当前位置', 'Current'),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: palette.accent,
                      ),
                    ),
                  )
                else if (onTravel != null)
                  FilledButton.tonalIcon(
                    onPressed: travelEnabled ? onTravel : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: palette.accent.withValues(alpha: 0.14),
                      foregroundColor: palette.accent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      minimumSize: const Size(0, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.directions_walk_rounded, size: 14),
                    label: Text(
                      strings.text('前往此处', 'Travel'),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                const SizedBox(width: 4),
                IconButton(
                  onPressed: onClose,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: palette.muted,
                  ),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                ),
              ],
            ),
            if (location.summary.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                location.summary.trim(),
                style: TextStyle(
                  fontSize: 12.5,
                  color: palette.text.withValues(alpha: 0.82),
                  height: 1.4,
                ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (location.tags.isNotEmpty || charactersHere.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final character in charactersHere)
                    _DetailChip(
                      palette: palette,
                      icon: Icons.person_outline_rounded,
                      label: character.name,
                      highlighted: true,
                    ),
                  for (final tag in location.tags)
                    _DetailChip(palette: palette, label: tag),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CharacterDetailCard extends StatelessWidget {
  const _CharacterDetailCard({
    required this.palette,
    required this.character,
    required this.locationName,
    required this.relations,
    required this.allCharacters,
    required this.onClose,
  });

  final _MapPalette palette;
  final ChatMapCharacter character;
  final String? locationName;
  final List<ChatMapRelation> relations;
  final List<ChatMapCharacter> allCharacters;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final strings = NyxStrings.of(context);
    final nameById = {
      for (final item in allCharacters) item.id: item.name,
    };

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface.withValues(alpha: palette.isDark ? 0.94 : 0.97),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.border),
        boxShadow: [
          BoxShadow(
            color: palette.shadowColor.withValues(
              alpha: palette.isDark ? 0.45 : 0.16,
            ),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          character.name,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: palette.text,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (character.role.trim().isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            character.role.trim(),
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.muted,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (locationName != null)
                  _DetailChip(
                    palette: palette,
                    icon: Icons.place_outlined,
                    label: locationName!,
                  ),
                const SizedBox(width: 4),
                IconButton(
                  onPressed: onClose,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: palette.muted,
                  ),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                ),
              ],
            ),
            if (character.attitude.trim().isNotEmpty ||
                character.summary.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                [
                  if (character.attitude.trim().isNotEmpty)
                    '${strings.text('态度', 'Attitude')}: ${character.attitude.trim()}',
                  if (character.summary.trim().isNotEmpty)
                    character.summary.trim(),
                ].join(' · '),
                style: TextStyle(
                  fontSize: 12.5,
                  color: palette.text.withValues(alpha: 0.82),
                  height: 1.4,
                ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (relations.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final relation in relations.take(5))
                    _DetailChip(
                      palette: palette,
                      tint: palette.sentimentColor(relation.sentiment),
                      label:
                          '${relation.fromId == character.id ? (nameById[relation.toId] ?? relation.toId) : (nameById[relation.fromId] ?? relation.fromId)} · ${relation.label}',
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DetailChip extends StatelessWidget {
  const _DetailChip({
    required this.palette,
    required this.label,
    this.icon,
    this.tint,
    this.highlighted = false,
  });

  final _MapPalette palette;
  final String label;
  final IconData? icon;
  final Color? tint;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final effectiveTint = tint ?? (highlighted ? palette.accent : null);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: effectiveTint != null
            ? effectiveTint.withValues(alpha: palette.isDark ? 0.18 : 0.11)
            : palette.surfaceAlt.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: effectiveTint != null
              ? effectiveTint.withValues(alpha: 0.35)
              : palette.border.withValues(alpha: 0.7),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: effectiveTint ?? palette.muted),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: effectiveTint ?? palette.text.withValues(alpha: 0.85),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyGraphPlaceholder extends StatelessWidget {
  const _EmptyGraphPlaceholder({
    required this.palette,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.running,
    required this.onSyncNow,
  });

  final _MapPalette palette;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool running;
  final VoidCallback? onSyncNow;

  @override
  Widget build(BuildContext context) {
    final strings = NyxStrings.of(context);
    return Container(
      color: palette.canvasBg,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: palette.surface,
              border: Border.all(color: palette.border),
            ),
            child: Icon(icon, size: 26, color: palette.accent),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: palette.text,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              color: palette.muted,
              height: 1.45,
            ),
          ),
          if (onSyncNow != null) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: running ? null : onSyncNow,
              style: FilledButton.styleFrom(
                backgroundColor: palette.accent,
                foregroundColor: palette.accentText,
              ),
              icon: running
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: palette.accentText,
                      ),
                    )
                  : const Icon(Icons.sync_rounded, size: 16),
              label: Text(
                running
                    ? strings.text('正在同步...', 'Syncing...')
                    : strings.text('立即同步图谱', 'Sync graph now'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

final class _GraphEdge {
  const _GraphEdge({
    required this.fromId,
    required this.toId,
    required this.from,
    required this.to,
    required this.fromRadius,
    required this.toRadius,
    required this.label,
    required this.color,
    required this.strength,
    required this.highlighted,
    required this.dimmed,
  });

  final String fromId;
  final String toId;
  final Offset from;
  final Offset to;
  final double fromRadius;
  final double toRadius;
  final String label;
  final Color color;
  final double strength;
  final bool highlighted;
  final bool dimmed;
}

class _SpatialBackdropPainter extends CustomPainter {
  const _SpatialBackdropPainter({
    required this.palette,
    required this.center,
    required this.ringRadii,
    required this.ambient,
  }) : super(repaint: ambient);

  final _MapPalette palette;
  final Offset center;
  final List<Size> ringRadii;
  final Animation<double> ambient;

  @override
  void paint(Canvas canvas, Size size) {
    final breath = 0.5 + 0.5 * math.sin(ambient.value * 2 * math.pi);
    final bgPaint = Paint()
      ..shader = RadialGradient(
        center: Alignment.center,
        radius: 0.72,
        colors: [palette.canvasBg, palette.canvasVignette],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bgPaint);

    // 轻量呼吸核心光晕，提示空间圆心
    final glowWidth = 360.0 + breath * 48.0;
    final glowHeight = 300.0 + breath * 40.0;
    final centerGlow = Paint()
      ..shader = RadialGradient(
        colors: [
          palette.accent.withValues(
            alpha: (palette.isDark ? 0.09 : 0.06) + breath * 0.05,
          ),
          palette.accent.withValues(alpha: 0.0),
        ],
      ).createShader(
        Rect.fromCenter(center: center, width: glowWidth, height: glowHeight),
      );
    canvas.drawOval(
      Rect.fromCenter(center: center, width: glowWidth, height: glowHeight),
      centerGlow,
    );

    // 低对比度点阵纹理，强化自由画布的平移与缩放反馈
    final dotPaint = Paint()
      ..color = palette.muted.withValues(alpha: palette.isDark ? 0.12 : 0.14);
    const gridStep = 44.0;
    for (double posY = 24; posY < size.height; posY += gridStep) {
      for (double posX = 24; posX < size.width; posX += gridStep) {
        canvas.drawCircle(Offset(posX, posY), 1.05, dotPaint);
      }
    }

    // 缓慢旋转的椭圆同心轨道，拉开近远圈层景深并营造呼吸感
    for (var index = 0; index < ringRadii.length; index++) {
      final radiusX = ringRadii[index].width;
      final radiusY = ringRadii[index].height;
      final phaseShift =
          (index == 0 ? 1.0 : -0.65) * ambient.value * 2 * math.pi * 0.06;
      final orbitPaint = Paint()
        ..color = (index == 0 ? palette.accent : palette.muted).withValues(
          alpha: index == 0
              ? (palette.isDark ? 0.18 : 0.14) + breath * 0.04
              : (palette.isDark ? 0.14 : 0.12),
        )
        ..strokeWidth = index == 0 ? 1.15 : 0.95
        ..style = PaintingStyle.stroke;
      _drawDashedEllipse(
        canvas,
        center,
        radiusX,
        radiusY,
        orbitPaint,
        dashSteps: 72,
        phaseShift: phaseShift,
      );
    }
  }

  void _drawDashedEllipse(
    Canvas canvas,
    Offset centerPoint,
    double radiusX,
    double radiusY,
    Paint paint, {
    required int dashSteps,
    double phaseShift = 0,
  }) {
    for (var index = 0; index < dashSteps; index += 2) {
      final startAngle = phaseShift + (2 * math.pi * index) / dashSteps;
      final endAngle = phaseShift + (2 * math.pi * (index + 1)) / dashSteps;
      final path = Path()
        ..moveTo(
          centerPoint.dx + radiusX * math.cos(startAngle),
          centerPoint.dy + radiusY * math.sin(startAngle),
        )
        ..lineTo(
          centerPoint.dx + radiusX * math.cos(endAngle),
          centerPoint.dy + radiusY * math.sin(endAngle),
        );
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SpatialBackdropPainter oldDelegate) =>
      oldDelegate.palette.bg != palette.bg ||
      oldDelegate.palette.accent != palette.accent ||
      oldDelegate.palette.isDark != palette.isDark;
}

class _SpatialEdgePainter extends CustomPainter {
  const _SpatialEdgePainter({
    required this.palette,
    required this.edges,
    required this.canvasCenter,
    required this.nodeRects,
    required this.ambient,
  }) : super(repaint: ambient);

  final _MapPalette palette;
  final List<_GraphEdge> edges;
  final Offset canvasCenter;
  final List<Rect> nodeRects;
  final Animation<double> ambient;

  @override
  void paint(Canvas canvas, Size size) {
    final ordered = [...edges]
      ..sort(
        (first, second) =>
            (first.highlighted ? 1 : 0).compareTo(second.highlighted ? 1 : 0),
      );
    final placedLabels = <Rect>[];
    final phase = ambient.value;
    final breath = 0.5 + 0.5 * math.sin(phase * 2 * math.pi);

    for (var edgeIndex = 0; edgeIndex < ordered.length; edgeIndex++) {
      final edge = ordered[edgeIndex];
      final delta = edge.to - edge.from;
      final distance = delta.distance;
      if (distance < 1) continue;

      final direction = delta / distance;
      final start =
          edge.from + direction * math.min(edge.fromRadius, distance * 0.35);
      final end =
          edge.to - direction * math.min(edge.toRadius, distance * 0.35);

      final midpoint = Offset((start.dx + end.dx) / 2, (start.dy + end.dy) / 2);
      final perpendicular = Offset(-direction.dy, direction.dx);
      final fromCenter = midpoint - canvasCenter;
      final bendSign =
          (perpendicular.dx * fromCenter.dx +
                  perpendicular.dy * fromCenter.dy) >=
              0
          ? 1.0
          : -1.0;
      // 柔和的 S 型三次贝塞尔曲线 + 随时间微幅呼吸起伏，消除硬折与呆板感
      final sway = math.sin(phase * 2 * math.pi + edgeIndex * 0.9) * 5.0;
      final bow = math.min(62.0, distance * 0.22) * bendSign;
      final c1 = Offset.lerp(start, end, 0.32)! +
          perpendicular * (bow * 0.85 + sway);
      final c2 = Offset.lerp(start, end, 0.68)! +
          perpendicular * (bow * 0.42 - sway * 0.75);

      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, end.dx, end.dy);

      final alpha = edge.dimmed
          ? 0.14
          : (edge.highlighted ? 0.92 : (0.38 + edge.strength * 0.34));
      final strokeWidth = edge.highlighted
          ? 2.4
          : (1.2 + edge.strength * 0.9);

      // 柔和底层气韵光晕
      if (!edge.dimmed) {
        final auraAlpha = edge.highlighted
            ? (palette.isDark ? 0.22 : 0.14) + breath * 0.06
            : (palette.isDark ? 0.07 : 0.05) + breath * 0.03;
        final haloPaint = Paint()
          ..color = edge.color.withValues(alpha: auraAlpha)
          ..strokeWidth = strokeWidth + (edge.highlighted ? 6.0 : 3.4)
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..maskFilter = MaskFilter.blur(
            BlurStyle.normal,
            edge.highlighted ? 4.5 : 2.6,
          );
        canvas.drawPath(path, haloPaint);
      }

      // 沿曲线起止渐隐渐变，像水流一样轻盈过渡
      final linePaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            edge.color.withValues(alpha: alpha * 0.45),
            edge.color.withValues(alpha: alpha),
            edge.color.withValues(alpha: alpha * 0.65),
          ],
          stops: const [0.0, 0.52, 1.0],
        ).createShader(Rect.fromPoints(start, end).inflate(24))
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(path, linePaint);

      // 沿曲线持续滑行的流水光丝与微光水滴
      if (!edge.dimmed) {
        final metrics = path.computeMetrics();
        for (final metric in metrics) {
          final length = metric.length;
          if (length < 8) continue;
          final flowOffset = (phase + edgeIndex * 0.19) % 1.0;
          final ribbonLen = math.min(
            length * (edge.highlighted ? 0.30 : 0.22),
            edge.highlighted ? 72.0 : 46.0,
          );
          final headDist = flowOffset * length;
          final tailDist = math.max(0.0, headDist - ribbonLen);
          if (headDist - tailDist > 2) {
            final flowSegment = metric.extractPath(tailDist, headDist);
            final flowPaint = Paint()
              ..color = edge.color.withValues(
                alpha: edge.highlighted ? 0.92 : 0.58,
              )
              ..strokeWidth = strokeWidth + (edge.highlighted ? 1.1 : 0.55)
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.4);
            canvas.drawPath(flowSegment, flowPaint);
          }
          final headTangent = metric.getTangentForOffset(headDist);
          if (headTangent != null) {
            canvas.drawCircle(
              headTangent.position,
              edge.highlighted ? 3.1 : 2.1,
              Paint()
                ..color = edge.color.withValues(
                  alpha: edge.highlighted ? 0.95 : 0.65,
                )
                ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.8),
            );
            canvas.drawCircle(
              headTangent.position,
              edge.highlighted ? 1.5 : 1.0,
              Paint()
                ..color = palette.surface.withValues(
                  alpha: edge.highlighted ? 0.95 : 0.72,
                ),
            );
          }
        }
      }

      // 柔和的终端光点替代生硬的三角箭头
      final endGlowRadius = edge.highlighted ? 4.2 : 2.8;
      canvas.drawCircle(
        end,
        endGlowRadius,
        Paint()
          ..color = edge.color.withValues(alpha: alpha * 0.28)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.0),
      );
      canvas.drawCircle(
        end,
        edge.highlighted ? 2.4 : 1.7,
        Paint()..color = edge.color.withValues(alpha: alpha),
      );

      final trimmed = edge.label.trim();
      if (trimmed.isEmpty || edge.dimmed) continue;
      final textPainter = TextPainter(
        text: TextSpan(
          text: trimmed,
          style: TextStyle(
            fontSize: edge.highlighted ? 10.6 : 9.6,
            fontWeight: edge.highlighted ? FontWeight.w600 : FontWeight.w500,
            color: edge.highlighted
                ? palette.text
                : palette.text.withValues(alpha: 0.78),
          ),
        ),
        maxLines: 1,
        ellipsis: '…',
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 96);

      Offset? chosenCenter;
      Rect? chosenRect;
      const sampleRatios = [0.5, 0.38, 0.62, 0.3, 0.7];
      for (final ratio in sampleRatios) {
        final point = _sampleCubic(start, c1, c2, end, ratio);
        final candidate = Rect.fromCenter(
          center: point,
          width: textPainter.width + 14,
          height: textPainter.height + 6,
        );
        final hitsNode = nodeRects.any(
          (nodeRect) => nodeRect.deflate(6).overlaps(candidate),
        );
        final hitsLabel = placedLabels.any(
          (labelRect) => labelRect.inflate(3).overlaps(candidate),
        );
        if (!hitsNode && !hitsLabel) {
          chosenCenter = point;
          chosenRect = candidate;
          break;
        }
      }
      if (chosenCenter == null || chosenRect == null) {
        if (!edge.highlighted) continue;
        chosenCenter = _sampleCubic(start, c1, c2, end, 0.5);
        chosenRect = Rect.fromCenter(
          center: chosenCenter,
          width: textPainter.width + 14,
          height: textPainter.height + 6,
        );
      }
      placedLabels.add(chosenRect);

      final pill = RRect.fromRectAndRadius(
        chosenRect,
        const Radius.circular(999),
      );
      canvas.drawRRect(
        pill,
        Paint()
          ..color = palette.surface.withValues(
            alpha: palette.isDark ? 0.9 : 0.94,
          ),
      );
      canvas.drawRRect(
        pill,
        Paint()
          ..color = edge.highlighted
              ? edge.color.withValues(alpha: 0.65)
              : palette.border.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = edge.highlighted ? 1.15 : 0.85,
      );
      textPainter.paint(
        canvas,
        Offset(
          chosenCenter.dx - textPainter.width / 2,
          chosenCenter.dy - textPainter.height / 2,
        ),
      );
    }
  }

  Offset _sampleCubic(
    Offset p0,
    Offset p1,
    Offset p2,
    Offset p3,
    double t,
  ) {
    final u = 1 - t;
    final tt = t * t;
    final uu = u * u;
    final uuu = uu * u;
    final ttt = tt * t;
    return Offset(
      uuu * p0.dx + 3 * uu * t * p1.dx + 3 * u * tt * p2.dx + ttt * p3.dx,
      uuu * p0.dy + 3 * uu * t * p1.dy + 3 * u * tt * p2.dy + ttt * p3.dy,
    );
  }

  @override
  bool shouldRepaint(covariant _SpatialEdgePainter oldDelegate) => true;
}

Map<String, _NodeLayout> _layoutSpatialNodes({
  required List<String> ids,
  required String? centerId,
  required Map<String, double> weights,
  required double width,
  required double height,
}) {
  final result = <String, _NodeLayout>{};
  if (ids.isEmpty) return result;
  final center = Offset(width / 2, height / 2);
  final effectiveCenter = (centerId != null && ids.contains(centerId))
      ? centerId
      : ids.first;
  result[effectiveCenter] = _NodeLayout(
    center: center,
    depthLayer: 0,
    radius: 30,
    opacity: 1.0,
  );
  if (ids.length == 1) return result;

  final others = [
    for (final id in ids)
      if (id != effectiveCenter) id,
  ]..sort(
      (first, second) => (weights[second] ?? 0).compareTo(weights[first] ?? 0),
    );

  final ring1Count = others.length <= 5 ? others.length : 4;
  const ring1Rx = 172.0;
  const ring1Ry = 228.0;
  for (var index = 0; index < ring1Count; index++) {
    final angle = -math.pi / 2 + (2 * math.pi * index) / ring1Count + 0.28;
    result[others[index]] = _NodeLayout(
      center: Offset(
        center.dx + ring1Rx * math.cos(angle),
        center.dy + ring1Ry * math.sin(angle),
      ),
      depthLayer: 1,
      radius: 23,
      opacity: 0.94,
    );
  }

  final remaining = others.length - ring1Count;
  if (remaining > 0) {
    const ring2Rx = 276.0;
    const ring2Ry = 356.0;
    final angleOffset = remaining == 2 ? (math.pi / 4) : (math.pi / ring1Count);
    for (var index = 0; index < remaining; index++) {
      final angle =
          -math.pi / 2 + angleOffset + (2 * math.pi * index) / remaining;
      result[others[ring1Count + index]] = _NodeLayout(
        center: Offset(
          center.dx + ring2Rx * math.cos(angle),
          center.dy + ring2Ry * math.sin(angle),
        ),
        depthLayer: 2,
        radius: 18,
        opacity: 0.74,
      );
    }
  }
  return result;
}

Rect _computeBounds(Iterable<_NodeLayout> layouts) {
  if (layouts.isEmpty) {
    return const Rect.fromLTWH(200, 200, 640, 640);
  }
  double minX = double.infinity;
  double maxX = double.negativeInfinity;
  double minY = double.infinity;
  double maxY = double.negativeInfinity;
  for (final layout in layouts) {
    minX = math.min(minX, layout.center.dx - layout.radius - 68);
    maxX = math.max(maxX, layout.center.dx + layout.radius + 68);
    minY = math.min(minY, layout.center.dy - layout.radius - 40);
    maxY = math.max(maxY, layout.center.dy + layout.radius + 64);
  }
  return Rect.fromLTRB(minX, minY, maxX, maxY);
}

double _sentimentWeight(ChatRelationSentiment sentiment) {
  switch (sentiment) {
    case ChatRelationSentiment.romantic:
      return 2.6;
    case ChatRelationSentiment.friendly:
      return 2.0;
    case ChatRelationSentiment.hostile:
      return 1.8;
    case ChatRelationSentiment.tense:
      return 1.3;
    case ChatRelationSentiment.neutral:
      return 0.6;
  }
}

class _FreeSpatialViewport extends StatefulWidget {
  const _FreeSpatialViewport({
    required this.palette,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.contentBounds,
    required this.bottomControlsInset,
    required this.hasCustomOffsets,
    required this.focusPoint,
    required this.focusNonce,
    required this.searchActive,
    required this.onSearchTap,
    required this.onScaleChanged,
    required this.onBackgroundTap,
    required this.onResetLayout,
    required this.child,
  });

  final _MapPalette palette;
  final double canvasWidth;
  final double canvasHeight;
  final Rect contentBounds;
  final double bottomControlsInset;
  final bool hasCustomOffsets;
  final Offset? focusPoint;
  final int focusNonce;
  final bool searchActive;
  final VoidCallback onSearchTap;
  final ValueChanged<double> onScaleChanged;
  final VoidCallback onBackgroundTap;
  final VoidCallback onResetLayout;
  final Widget child;

  @override
  State<_FreeSpatialViewport> createState() => _FreeSpatialViewportState();
}

class _FreeSpatialViewportState extends State<_FreeSpatialViewport> {
  static const double _minScale = 0.35;
  static const double _maxScale = 2.6;

  final TransformationController _controller = TransformationController();
  Size? _viewportSize;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_handleTransformChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_handleTransformChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _FreeSpatialViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusNonce != oldWidget.focusNonce &&
        widget.focusPoint != null) {
      _focusOn(widget.focusPoint!);
    }
  }

  void _focusOn(Offset scenePoint) {
    final viewport = _viewportSize;
    if (viewport == null || viewport.width <= 0 || viewport.height <= 0) return;
    final currentScale = _controller.value.getMaxScaleOnAxis();
    final nextScale = currentScale.clamp(0.95, 1.35);
    final dx = viewport.width / 2 - scenePoint.dx * nextScale;
    final dy = viewport.height * 0.42 - scenePoint.dy * nextScale;
    _controller.value = Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(nextScale, nextScale, 1, 1);
  }

  void _handleTransformChanged() {
    widget.onScaleChanged(_controller.value.getMaxScaleOnAxis());
  }

  void _fitToContent(Size viewport) {
    if (viewport.width <= 0 || viewport.height <= 0) return;
    final bounds = widget.contentBounds;
    final scaleX = (viewport.width * 0.92) / math.max(bounds.width, 280);
    final scaleY = (viewport.height * 0.86) / math.max(bounds.height, 280);
    final minFillScale = math.max(
      viewport.width / widget.canvasWidth,
      viewport.height / widget.canvasHeight,
    );
    final scale = math
        .max(math.min(scaleX, scaleY), minFillScale)
        .clamp(0.55, 1.15);
    final dx = viewport.width / 2 - bounds.center.dx * scale;
    final dy = viewport.height / 2 - bounds.center.dy * scale;
    _controller.value = Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void _zoomBy(double factor) {
    final viewport = _viewportSize;
    if (viewport == null) return;
    final current = _controller.value;
    final currentScale = current.getMaxScaleOnAxis();
    final nextScale = (currentScale * factor).clamp(_minScale, _maxScale);
    if ((nextScale - currentScale).abs() < 0.001) return;

    final focal = Offset(viewport.width / 2, viewport.height / 2);
    final sceneFocal = _controller.toScene(focal);
    final dx = focal.dx - sceneFocal.dx * nextScale;
    final dy = focal.dy - sceneFocal.dy * nextScale;
    _controller.value = Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(nextScale, nextScale, 1, 1);
  }

  void _resetAll() {
    widget.onResetLayout();
    final viewport = _viewportSize;
    if (viewport != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fitToContent(viewport);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = NyxStrings.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.biggest;
        if (!_initialized || _viewportSize != viewport) {
          _viewportSize = viewport;
          if (!_initialized) {
            _initialized = true;
            _fitToContent(viewport);
          }
        }

        return Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(
                color: widget.palette.canvasVignette,
                child: GestureDetector(
                  onTap: widget.onBackgroundTap,
                  behavior: HitTestBehavior.translucent,
                  child: InteractiveViewer(
                    transformationController: _controller,
                    constrained: false,
                    boundaryMargin: const EdgeInsets.symmetric(
                      horizontal: 64,
                      vertical: 36,
                    ),
                    minScale: _minScale,
                    maxScale: _maxScale,
                    child: widget.child,
                  ),
                ),
              ),
            ),
            AnimatedPositioned(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              right: 12,
              bottom: widget.bottomControlsInset,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: widget.palette.surface.withValues(
                    alpha: widget.palette.isDark ? 0.88 : 0.94,
                  ),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: widget.palette.border.withValues(alpha: 0.85),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: widget.palette.shadowColor.withValues(
                        alpha: widget.palette.isDark ? 0.35 : 0.12,
                      ),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 4,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _MicroControlButton(
                        palette: widget.palette,
                        icon: Icons.search_rounded,
                        tooltip: strings.text('搜索定位', 'Search & locate'),
                        active: widget.searchActive,
                        onTap: widget.onSearchTap,
                      ),
                      Divider(
                        height: 6,
                        thickness: 1,
                        indent: 6,
                        endIndent: 6,
                        color: widget.palette.border.withValues(alpha: 0.6),
                      ),
                      _MicroControlButton(
                        palette: widget.palette,
                        icon: Icons.add_rounded,
                        tooltip: strings.text('放大', 'Zoom in'),
                        onTap: () => _zoomBy(1.25),
                      ),
                      _MicroControlButton(
                        palette: widget.palette,
                        icon: Icons.remove_rounded,
                        tooltip: strings.text('缩小', 'Zoom out'),
                        onTap: () => _zoomBy(0.8),
                      ),
                      Divider(
                        height: 6,
                        thickness: 1,
                        indent: 6,
                        endIndent: 6,
                        color: widget.palette.border.withValues(alpha: 0.6),
                      ),
                      _MicroControlButton(
                        palette: widget.palette,
                        icon: widget.hasCustomOffsets
                            ? Icons.restart_alt_rounded
                            : Icons.center_focus_strong_rounded,
                        tooltip: widget.hasCustomOffsets
                            ? strings.text('重置布局与视角', 'Reset layout & view')
                            : strings.text('适配视角', 'Fit to view'),
                        onTap: _resetAll,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MicroControlButton extends StatelessWidget {
  const _MicroControlButton({
    required this.palette,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  final _MapPalette palette;
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: 32,
            height: 32,
            decoration: active
                ? BoxDecoration(
                    shape: BoxShape.circle,
                    color: palette.accent.withValues(alpha: 0.16),
                  )
                : null,
            child: Icon(
              icon,
              size: 17,
              color: active ? palette.accent : palette.text,
            ),
          ),
        ),
      ),
    );
  }
}
