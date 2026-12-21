// 订阅会话执行管理器并挂载可选插件 surface，关闭面板不影响脚本执行或文档租约。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_runtime_panel.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_session_routes.dart';

import '../view_models/chat_plugin_execution_controller.dart';
import '../view_models/chat_plugin_generation_controller.dart';
import 'chat_plugin_generation_confirmation.dart';

class ChatPluginPanels extends StatefulWidget {
  const ChatPluginPanels({
    super.key,
    required this.controller,
    required this.onOpenSettings,
    this.panelsVisible = true,
  });

  final ChatPluginExecutionController controller;
  final VoidCallback onOpenSettings;
  final bool panelsVisible;

  @override
  State<ChatPluginPanels> createState() => _ChatPluginPanelsState();
}

class _ChatPluginPanelsState extends State<ChatPluginPanels>
    with WidgetsBindingObserver {
  ModalRoute<dynamic>? _route;
  PluginSessionRoutes? _sessionRoutes;
  int _selected = 0;
  bool _foreground = true;
  late final ChatPluginGenerationSurface _generationSurface;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _foreground =
        binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
    _generationSurface = ChatPluginGenerationSurface(
      isCurrent: () => mounted && _foreground && _routeAllowed,
      onFailure: (message) {
        if (!mounted) return;
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(message)));
      },
    );
    widget.controller.addListener(_onController);
    widget.controller.generation.attachSurface(_generationSurface);
  }

  @override
  void didUpdateWidget(ChatPluginPanels oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onController);
      oldWidget.controller.generation.detachSurface(_generationSurface);
      widget.controller.addListener(_onController);
      widget.controller.generation.attachSurface(_generationSurface);
      _selected = 0;
    }
    _bindRoutes();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextRoute = ModalRoute.of(context);
    if (_route != nextRoute) {
      _route?.animation?.removeStatusListener(_onRouteAnimation);
      _route = nextRoute;
      _route?.animation?.addStatusListener(_onRouteAnimation);
    }
    _bindRoutes();
    widget.controller.setDark(Theme.of(context).brightness == Brightness.dark);
  }

  bool get _routeAllowed =>
      _sessionRoutes?.isCurrent(_route) ?? (_route?.isCurrent ?? true);

  void _bindRoutes() {
    final host = widget.controller.nativeHost;
    final routes = host == null
        ? null
        : PluginSessionRoutes.forRegistry(host.registry);
    if (identical(routes, _sessionRoutes)) return;
    _sessionRoutes?.removeListener(_routeStateChanged);
    _sessionRoutes = routes;
    routes?.addListener(_routeStateChanged);
  }

  void _onRouteAnimation(AnimationStatus _) => _routeStateChanged();

  void _routeStateChanged() => widget.controller.generation.checkCurrent();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    widget.controller.generation.checkCurrent();
  }

  void _onController() {
    if (!mounted) return;
    _bindRoutes();
    setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _route?.animation?.removeStatusListener(_onRouteAnimation);
    _sessionRoutes?.removeListener(_routeStateChanged);
    widget.controller.removeListener(_onController);
    widget.controller.generation.detachSurface(_generationSurface);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entries = [
      if (widget.panelsVisible)
        for (final entry in widget.controller.entries)
          if (entry.grant.capabilities.contains('ui.render')) entry,
    ];
    final consent = widget.controller.generation.consent;
    if (entries.isEmpty && consent == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final index = entries.isEmpty
        ? 0
        : _selected.clamp(0, entries.length - 1).toInt();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(top: BorderSide(color: theme.dividerColor)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (entries.length > 1)
            SizedBox(
              height: 48,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: entries.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) => Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 160),
                    child: NyxOptionChip(
                      label: entries[i].name,
                      compact: true,
                      selected: i == index,
                      onTap: () {
                        if (i != index) setState(() => _selected = i);
                      },
                    ),
                  ),
                ),
              ),
            ),
          if (consent != null && consent.isCurrent())
            ChatPluginGenerationConfirmation(
              name: consent.name,
              spec: consent.request.spec,
              onApprove: () => consent.resolve(true),
              onDecline: () => consent.resolve(false),
            ),
          if (entries.isNotEmpty)
            if (entries[index].runtime case final runtime?)
              PluginRuntimePanel(
                key: ObjectKey(runtime),
                runtime: runtime,
                height: 96,
              )
            else
              SizedBox(
                height: 48,
                child: Center(
                  child: TextButton(
                    onPressed: widget.onOpenSettings,
                    child: Text(
                      NyxStrings.tr(
                        context,
                        '${entries[index].name}未能载入，检查授权',
                        'Could not load ${entries[index].name}. Check permissions',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
