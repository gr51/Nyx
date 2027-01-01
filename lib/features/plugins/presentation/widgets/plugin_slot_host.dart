// 将当前会话的原生插件槽位贡献渲染为 Flutter 控件和可返回的浮层。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';

import '../../domain/models/plugin_abi_v2.dart';
import '../../domain/services/nyx_plugin_sdk.dart';
import 'plugin_settings_view.dart';
import 'status_hud_contribution.dart';

typedef PluginSuggestionSelected = FutureOr<void> Function(
  String text,
  Map<String, Object?> contextData,
);

typedef PluginSandboxCard = ({String cardId, String protocol});

class PluginSlotScope extends InheritedWidget {
  const PluginSlotScope({
    super.key,
    required this.registry,
    this.readSandboxCard,
    this.onSuggestionSelected,
    required super.child,
  });

  final NyxPluginRuntimeRegistry registry;
  final PluginSandboxCard? Function()? readSandboxCard;
  final PluginSuggestionSelected? onSuggestionSelected;

  static PluginSlotScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PluginSlotScope>();

  @override
  bool updateShouldNotify(PluginSlotScope oldWidget) =>
      !identical(registry, oldWidget.registry) ||
      readSandboxCard != oldWidget.readSandboxCard ||
      onSuggestionSelected != oldWidget.onSuggestionSelected;
}

/// 插入对应的原生 UI 槽位；每个会话只挂载一个 chatOverlay 宿主。
class PluginSlotHost extends StatelessWidget {
  const PluginSlotHost({
    super.key,
    required this.slot,
    this.contextData = const {},
  });

  final PluginSlotId slot;
  final Map<String, Object?> contextData;

  @override
  Widget build(BuildContext context) {
    final scope = PluginSlotScope.maybeOf(context);
    if (scope == null) return const SizedBox.shrink();
    final registry = scope.registry;
    final data = Map<String, Object?>.unmodifiable({
      ...contextData,
      'slot': slot.id,
      'sessionId': registry.sessionId,
    });
    return StreamBuilder<int>(
      stream: registry.changes,
      builder: (context, _) {
        final contributions = registry
            .contributionsFor(slot)
            .where((item) => _matchesContext(item, data, slot))
            .toList(growable: false);
        final children = [
          for (final item in contributions)
            KeyedSubtree(
              key: ValueKey((item.pluginId, item.contributionId)),
              child: _buildItem(context, scope, item, data),
            ),
        ];
        final Widget content;
        if (children.isEmpty) {
          content = const SizedBox.shrink();
        } else if (slot == PluginSlotId.messageAfterContent ||
            slot == PluginSlotId.messageInlineCard ||
            slot == PluginSlotId.chatStatusHud ||
            slot == PluginSlotId.stageOverlay ||
            slot == PluginSlotId.pluginPage ||
            slot == PluginSlotId.pluginSettings) {
          content = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          );
        } else if (slot == PluginSlotId.composerSuggestions) {
          content = Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: children,
              ),
            ),
          );
        } else {
          content = Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: children,
          );
        }
        return slot == PluginSlotId.chatOverlay
            ? _PluginOverlayOutlet(
                key: ObjectKey(registry),
                registry: registry,
                overlay: registry.overlay,
                contextData: data,
                child: content,
              )
            : content;
      },
    );
  }

  Widget _buildItem(
    BuildContext context,
    PluginSlotScope scope,
    PluginSlotContribution item,
    Map<String, Object?> data,
  ) {
    final registry = scope.registry;
    final settings = registry.settingsFor(item);
    final suggestion = item.metadata['text'];
    final canSuggest =
        slot == PluginSlotId.composerSuggestions &&
        scope.onSuggestionSelected != null;
    final isPanel =
        slot == PluginSlotId.chatOverlay &&
        NyxPluginOverlayKind.of(item) != NyxPluginOverlayKind.floatingButton;
    final VoidCallback? onPressed;
    if (item.enabled &&
        (item.onAction != null ||
            canSuggest ||
            isPanel ||
            (settings != null && settings.fields.isNotEmpty))) {
      onPressed = () {
        if (!registry.isCurrent(item)) return;
        if (isPanel) {
          registry.showOverlay(item);
        } else if (settings != null && settings.fields.isNotEmpty) {
          unawaited(
            _invoke(
              context,
              () => _openSettings(context, registry, item, settings),
            ),
          );
        } else if (item.onAction != null) {
          unawaited(_invoke(context, () => registry.runAction(item, data)));
        } else if (canSuggest) {
          unawaited(
            _invoke(context, () async {
              await scope.onSuggestionSelected!(
                suggestion is String ? suggestion : item.label,
                data,
              );
            }),
          );
        }
      };
    } else {
      onPressed = null;
    }

    final icon = _itemIcon(item);
    final label = Text(item.label);
    final subtitle = item.subtitle;
    switch (slot) {
      case PluginSlotId.messageAfterContent:
        final presentation = item.metadata['presentation'];
        if (presentation == 'form' || presentation == 'collapsible') {
          return _PluginContributionCard(
            key: ObjectKey(item),
            item: item,
            icon: icon,
            onAction: onPressed == null
                ? null
                : (values) => _invoke(context, () async {
                    await registry.runAction(item, {...data, ...values});
                  }),
          );
        }
        if (item.metadata['presentation'] == 'status') {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                icon,
                if (onPressed != null)
                  TextButton(onPressed: onPressed, child: label)
                else
                  Text(
                    item.label,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                if (subtitle != null)
                  Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          );
        }
        return Card(
          margin: const EdgeInsets.symmetric(vertical: 4),
          child: ListTile(
            leading: icon,
            title: label,
            subtitle: subtitle == null ? null : Text(subtitle),
            enabled: item.enabled,
            onTap: onPressed,
          ),
        );
      case PluginSlotId.messageActionMenu:
        return TextButton.icon(onPressed: onPressed, icon: icon, label: label);
      case PluginSlotId.composerLeading:
      case PluginSlotId.composerTrailing:
      case PluginSlotId.chatAppBarActions:
        return IconButton(
          tooltip: item.label,
          isSelected: item.selected,
          icon: icon,
          onPressed: onPressed,
        );
      case PluginSlotId.composerToolbar:
        return NyxOptionChip(
          icon: pluginSlotIcon(item.iconName),
          label: item.label,
          compact: true,
          selected: item.selected,
          onTap: onPressed,
        );
      case PluginSlotId.composerSuggestions:
        final iconName = item.iconName?.trim();
        return NyxOptionChip(
          icon: iconName == null || iconName.isEmpty
              ? null
              : pluginSlotIcon(iconName),
          label: item.label,
          compact: true,
          selected: false,
          onTap: onPressed,
        );
      case PluginSlotId.chatStatusHud:
        return StatusHudContribution(
          item: item,
          icon: icon,
          onPressed: onPressed,
        );
      case PluginSlotId.messageInlineCard:
        final body = item.metadata['body'];
        return Card(
          margin: const EdgeInsets.symmetric(vertical: 4),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(item.label, style: Theme.of(context).textTheme.titleSmall),
                if (item.subtitle != null) Text(item.subtitle!),
                if (body is String && body.isNotEmpty) Text(body),
                if (onPressed != null)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton(onPressed: onPressed, child: label),
                  ),
              ],
            ),
          ),
        );
      case PluginSlotId.stageOverlay:
        return Card(
          margin: const EdgeInsets.all(4),
          child: ListTile(
            leading: icon,
            title: label,
            subtitle: subtitle == null ? null : Text(subtitle),
            enabled: item.enabled,
            onTap: onPressed,
          ),
        );
      case PluginSlotId.chatOverlay:
        if (isPanel || onPressed == null) {
          return IconButton(
            tooltip: item.label,
            icon: icon,
            onPressed: onPressed,
          );
        }
        return FloatingActionButton.small(
          heroTag: null,
          tooltip: item.label,
          onPressed: onPressed,
          child: icon,
        );
      case PluginSlotId.pluginPage:
      case PluginSlotId.pluginSettings:
        return ListTile(
          leading: icon,
          title: label,
          subtitle: subtitle == null ? null : Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          enabled: onPressed != null,
          selected: item.selected,
          onTap: onPressed,
        );
    }
  }
}

class _PluginContributionCard extends StatefulWidget {
  const _PluginContributionCard({
    super.key,
    required this.item,
    required this.icon,
    required this.onAction,
  });

  final PluginSlotContribution item;
  final Widget icon;
  final Future<void> Function(Map<String, Object?> values)? onAction;

  @override
  State<_PluginContributionCard> createState() =>
      _PluginContributionCardState();
}

class _PluginContributionCardState extends State<_PluginContributionCard> {
  final _controllers = <String, TextEditingController>{};
  bool _busy = false;

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rawFields = widget.item.metadata['fields'];
    final seen = <String>{};
    final fields = rawFields is List
        ? rawFields
              .whereType<Map>()
              .where((field) {
                final key = field['key'];
                return key is String &&
                    RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,31}$').hasMatch(key) &&
                    seen.add(key);
              })
              .take(12)
              .toList(growable: false)
        : const <Map>[];
    final expanded = widget.item.metadata['expanded'] == true;
    final actionLabel = widget.item.metadata['actionLabel'];
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ExpansionTile(
        key: PageStorageKey(widget.item),
        initiallyExpanded: expanded,
        leading: widget.icon,
        title: Text(widget.item.label),
        subtitle: widget.item.subtitle == null
            ? null
            : Text(widget.item.subtitle!),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          for (final field in fields)
            TextField(
              enabled: widget.item.enabled && !_busy,
              controller: _controllers.putIfAbsent(
                field['key'] as String,
                () => TextEditingController(
                  text: field['initialValue'] is String
                      ? (field['initialValue'] as String).substring(
                          0,
                          (field['initialValue'] as String).length.clamp(
                            0,
                            4096,
                          ),
                        )
                      : '',
                ),
              ),
              maxLength: 4096,
              decoration: InputDecoration(
                labelText: field['label'] is String
                    ? field['label'] as String
                    : field['key'] as String,
                counterText: '',
              ),
            ),
          if (widget.onAction != null)
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: _busy
                    ? null
                    : () async {
                        setState(() => _busy = true);
                        try {
                          await widget.onAction!({
                            'formValues': {
                              for (final entry in _controllers.entries)
                                entry.key: entry.value.text,
                            },
                          });
                        } finally {
                          if (mounted) setState(() => _busy = false);
                        }
                      },
                child: Text(
                  actionLabel is String
                      ? actionLabel
                      : NyxStrings.tr(context, '执行', 'Run'),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

bool _matchesContext(
  PluginSlotContribution item,
  Map<String, Object?> contextData,
  PluginSlotId slot,
) {
  if ((slot == PluginSlotId.messageInlineCard ||
          slot == PluginSlotId.stageOverlay) &&
      (contextData['isUser'] != false ||
          contextData['isHidden'] == true ||
          contextData['isFolded'] == true ||
          contextData['isStreaming'] == true ||
          contextData['isSearching'] == true ||
          contextData['isStageHidden'] == true ||
          contextData['sourceMessageId'] is! String ||
          contextData['sourceSwipeIndex'] is! int ||
          contextData['sourceCandidateId'] is! String)) {
    return false;
  }
  if (item.metadata['assistantOnly'] == true && contextData['isUser'] == true) {
    return false;
  }
  if (item.metadata['requiresSource'] == true &&
      (contextData['sourceMessageId'] is! String ||
          contextData['sourceSwipeIndex'] is! int ||
          contextData['sourceCandidateId'] is! String)) {
    return false;
  }
  final expectedMessage = item.metadata['sourceMessageId'];
  if (expectedMessage is String &&
      expectedMessage != contextData['sourceMessageId']) {
    return false;
  }
  final expectedSwipe = item.metadata['sourceSwipeIndex'];
  if (expectedSwipe is int &&
      expectedSwipe != contextData['sourceSwipeIndex']) {
    return false;
  }
  final expectedCandidate = item.metadata['sourceCandidateId'];
  if (expectedCandidate is String &&
      expectedCandidate != contextData['sourceCandidateId']) {
    return false;
  }
  return true;
}

/// 插件可用的固定图标名；未知名称回落为 [fallback]。
IconData pluginSlotIcon(
  String? name, {
  IconData fallback = Icons.extension_outlined,
}) => switch (name) {
  'add' => Icons.add,
  'chat' => Icons.chat_bubble_outline,
  'check' => Icons.check,
  'edit' => Icons.edit_outlined,
  'favorite' => Icons.favorite_border,
  'info' => Icons.info_outline,
  'settings' => Icons.settings_outlined,
  'star' => Icons.star_border,
  _ => fallback,
};

Widget _itemIcon(PluginSlotContribution item) {
  final icon = Icon(pluginSlotIcon(
    item.iconName,
    fallback: item.slot == PluginSlotId.pluginSettings
        ? Icons.settings_outlined
        : Icons.extension_outlined,
  ));
  final badge = item.badge;
  return badge == null ? icon : Badge(label: Text(badge), child: icon);
}

Future<void> _invoke(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } on FormatException catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(error.message)));
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(NyxStrings.tr(context, '插件操作失败，请重试', 'Plugin action failed. Please retry.')),
      ),
    );
  }
}

Future<void> _openSettings(
  BuildContext context,
  NyxPluginRuntimeRegistry registry,
  PluginSlotContribution item,
  NyxPluginSettings settings,
) async {
  final navigator = Navigator.of(context);
  final route = MaterialPageRoute<void>(
    requestFocus: false,
    builder: (context) =>
        _PluginSettingsPage(title: item.label, settings: settings),
  );
  final subscription = registry.changes.listen((_) {
    if (route.isActive && registry.settingsFor(item) != settings) {
      navigator.removeRoute(route);
    }
  });
  try {
    await navigator.push(route);
  } finally {
    await subscription.cancel();
  }
}

class _PluginSettingsPage extends StatefulWidget {
  const _PluginSettingsPage({required this.title, required this.settings});

  final String title;
  final NyxPluginSettings settings;

  @override
  State<_PluginSettingsPage> createState() => _PluginSettingsPageState();
}

class _PluginSettingsPageState extends State<_PluginSettingsPage> {
  late Future<Map<String, Object?>> _values = widget.settings.read();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: SafeArea(
      child: FutureBuilder<Map<String, Object?>>(
        future: _values,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: () =>
                    setState(() => _values = widget.settings.read()),
                child: Text(
                  NyxStrings.tr(context, '无法读取设置，重试', 'Unable to load settings. Retry'),
                ),
              ),
            );
          }
          return SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.all(16),
            child: PluginSettingsView(
              fields: widget.settings.fields,
              values: snapshot.requireData,
              onChanged: (key, value) => widget.settings.set(key, value),
            ),
          );
        },
      ),
    ),
  );
}

class _PluginOverlayOutlet extends StatefulWidget {
  const _PluginOverlayOutlet({
    super.key,
    required this.registry,
    required this.overlay,
    required this.contextData,
    required this.child,
  });

  final NyxPluginRuntimeRegistry registry;
  final NyxPluginOverlay? overlay;
  final Map<String, Object?> contextData;
  final Widget child;

  @override
  State<_PluginOverlayOutlet> createState() => _PluginOverlayOutletState();
}

class _PluginOverlayOutletState extends State<_PluginOverlayOutlet> {
  ModalRoute<void>? _route;
  NyxPluginOverlay? _shown;

  @override
  void initState() {
    super.initState();
    if (widget.overlay != null) _scheduleSync();
  }

  @override
  void didUpdateWidget(covariant _PluginOverlayOutlet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.overlay, widget.overlay)) _scheduleSync();
  }

  void _scheduleSync() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncRoute();
    });
  }

  void _syncRoute() {
    final registry = widget.registry;
    final target = registry.overlay;
    if (identical(_shown, target)) return;
    final oldRoute = _route;
    _route = null;
    _shown = null;
    _removeRoute(oldRoute);
    if (target == null) return;

    final navigator = Navigator.maybeOf(context);
    if (navigator == null) {
      registry.dismissOverlay(target);
      return;
    }
    final item = target.contribution;
    final data = widget.contextData;
    final themes = InheritedTheme.capture(from: context, to: navigator.context);
    final strings = MaterialLocalizations.of(context);
    final ModalRoute<void> route;
    if (target.kind == NyxPluginOverlayKind.bottomSheet) {
      route = ModalBottomSheetRoute<void>(
        capturedThemes: themes,
        barrierLabel: strings.modalBarrierDismissLabel,
        modalBarrierColor: Colors.black54,
        isScrollControlled: false,
        useSafeArea: true,
        showDragHandle: true,
        requestFocus: false,
        builder: (context) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.label,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (item.subtitle case final subtitle?) Text(subtitle),
                Wrap(
                  children: _overlayActions(context, registry, target, data),
                ),
              ],
            ),
          ),
        ),
      );
    } else {
      route = DialogRoute<void>(
        context: context,
        themes: themes,
        requestFocus: false,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(item.label),
          content: item.subtitle == null ? null : Text(item.subtitle!),
          actions: _overlayActions(context, registry, target, data),
        ),
      );
    }
    _route = route;
    _shown = target;
    unawaited(
      navigator.push(route).then((_) {
        if (!identical(_route, route)) return;
        _route = null;
        _shown = null;
        registry.dismissOverlay(target);
      }),
    );
  }

  List<Widget> _overlayActions(
    BuildContext context,
    NyxPluginRuntimeRegistry registry,
    NyxPluginOverlay target,
    Map<String, Object?> data,
  ) {
    final s = NyxStrings.of(context);
    final item = target.contribution;
    final actionLabel = item.metadata['actionLabel'];
    return [
      TextButton(
        onPressed: () => Navigator.of(context).maybePop(),
        child: Text(s.close),
      ),
      if (item.onAction != null)
        TextButton(
          onPressed: () {
            if (identical(registry.overlay, target)) {
              unawaited(_invoke(context, () => registry.runAction(item, data)));
            }
          },
          child: Text(
            actionLabel is String ? actionLabel : s.text('执行', 'Run'),
          ),
        ),
    ];
  }

  static void _removeRoute(ModalRoute<void>? route) {
    if (route != null && route.isActive) route.navigator?.removeRoute(route);
  }

  @override
  void dispose() {
    final route = _route;
    final shown = _shown;
    final registry = widget.registry;
    _route = null;
    _shown = null;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _removeRoute(route);
        if (shown != null) registry.dismissOverlay(shown);
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
