// 在聊天界面展示插件扩展点内容：消息渲染器替换正文，会话层提供浮动入口、全屏层，并按插件请求每会话自动展开一次。
import 'package:material_ui/material_ui.dart';

import '../../domain/extensions/nyx_plugin_extensions.dart';
import '../../domain/services/nyx_plugin_sdk.dart';
import 'plugin_slot_host.dart';

/// 由聊天页提供的正文渲染器，Markdown 与 HTML 片段都交给它展示。
typedef PluginMarkdownBuilder = Widget Function(BuildContext context, String text);

Widget buildPluginContent(
  BuildContext context,
  NyxRenderedContent content,
  PluginMarkdownBuilder markdown,
) => switch (content) {
  NyxMarkdownContent(markdown: final text) => markdown(context, text),
  NyxHtmlContent(:final html) => markdown(context, html),
  NyxWidgetContent(:final build) => switch (build(context)) {
    final Widget widget => widget,
    _ => const SizedBox.shrink(),
  },
};

/// 按优先级询问消息渲染器，首个返回内容的渲染器替换正文；无渲染器时走 [fallback]。
class PluginMessageBody extends StatelessWidget {
  const PluginMessageBody({
    super.key,
    required this.message,
    required this.markdown,
    required this.fallback,
  });

  final NyxMessageRenderContext message;
  final PluginMarkdownBuilder markdown;
  final WidgetBuilder fallback;

  @override
  Widget build(BuildContext context) {
    final registry = PluginSlotScope.maybeOf(context)?.registry;
    if (registry == null) return fallback(context);
    return StreamBuilder<int>(
      stream: registry.changes,
      builder: (context, _) {
        final content = _render(registry);
        return content == null
            ? fallback(context)
            : buildPluginContent(context, content, markdown);
      },
    );
  }

  NyxRenderedContent? _render(NyxPluginRuntimeRegistry registry) {
    for (final item in registry.messageRenderers) {
      try {
        final content = item.value.render(message);
        if (content != null) return content;
      } on Object {
        continue;
      }
    }
    return null;
  }
}

/// 聊天上方的会话层入口。浮动层在原地展开，全屏层推入独立页面。
class PluginSessionLayers extends StatefulWidget {
  const PluginSessionLayers({super.key, required this.markdown});

  final PluginMarkdownBuilder markdown;

  @override
  State<PluginSessionLayers> createState() => _PluginSessionLayersState();
}

class _PluginSessionLayersState extends State<PluginSessionLayers> {
  /// 已自动展示过的 `会话/插件/会话层`，同一会话每层只自动展示一次（进程内有效）。
  static final _presented = <String>{};

  String? _open;
  bool _presentScheduled = false;

  @override
  Widget build(BuildContext context) {
    final registry = PluginSlotScope.maybeOf(context)?.registry;
    if (registry == null) return const SizedBox.shrink();
    return StreamBuilder<int>(
      stream: registry.changes,
      builder: (context, _) {
        _schedulePresent(registry);
        final layers = registry.sessionLayers;
        if (layers.isEmpty) return const SizedBox.shrink();
        final open = layers
            .where((item) => _key(item) == _open)
            .firstOrNull;
        // 页头右上角已有会话侧栏入口；浮动会话层从页头下方开始，避免遮挡。
        // 宿主栈从屏幕顶部起算，需要叠加状态栏高度。
        return PositionedDirectional(
          top: MediaQuery.paddingOf(context).top + kToolbarHeight + 8,
          end: 8,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in layers)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: IconButton.filledTonal(
                    key: ValueKey('plugin-layer-${_key(item)}'),
                    tooltip: item.value.label,
                    isSelected: _key(item) == _open,
                    onPressed: () => _activate(context, item),
                    icon: Icon(pluginSlotIcon(item.value.iconName)),
                  ),
                ),
              if (open != null) _floating(context, open.value),
            ],
          ),
        );
      },
    );
  }

  String _key(NyxRegisteredExtension<NyxSessionLayer> item) =>
      '${item.pluginId}/${item.value.id}';

  void _schedulePresent(NyxPluginRuntimeRegistry registry) {
    if (_presentScheduled || registry.presentRequest == null) return;
    _presentScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _presentScheduled = false;
      if (!mounted ||
          !identical(PluginSlotScope.maybeOf(context)?.registry, registry)) {
        return;
      }
      _present(registry);
    });
  }

  /// 插件请求的会话层每会话只自动展示一次；已有展开的会话层时不打断用户。
  void _present(NyxPluginRuntimeRegistry registry) {
    final request = registry.presentRequest;
    if (request == null) return;
    final item = registry.sessionLayers
        .where(
          (item) =>
              item.pluginId == request.pluginId &&
              item.value.id == request.layerId,
        )
        .firstOrNull;
    final once = '${registry.sessionId}/${request.pluginId}/${request.layerId}';
    final route = ModalRoute.of(context);
    if (item == null ||
        _presented.contains(once) ||
        _open != null ||
        (route != null && !route.isCurrent)) {
      registry.completePresent(request, false);
      return;
    }
    _presented.add(once);
    registry.completePresent(request, true);
    _activate(context, item);
  }

  void _activate(
    BuildContext context,
    NyxRegisteredExtension<NyxSessionLayer> item,
  ) {
    final layer = item.value;
    if (layer.kind == NyxSessionLayerKind.floating) {
      setState(() => _open = _open == _key(item) ? null : _key(item));
      return;
    }
    final scope = PluginSlotScope.maybeOf(context);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (route) => Scaffold(
          appBar: AppBar(title: Text(layer.label)),
          body: SafeArea(
            child: scope == null
                ? _content(route, layer)
                : PluginSlotScope(
                    registry: scope.registry,
                    onSuggestionSelected: scope.onSuggestionSelected,
                    child: Builder(builder: (inner) => _content(inner, layer)),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _floating(BuildContext context, NyxSessionLayer layer) {
    final size = MediaQuery.sizeOf(context);
    return Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: (size.width - 16).clamp(160, 360).toDouble(),
          maxHeight: (size.height * 0.5).clamp(120, 480).toDouble(),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: _content(context, layer),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, NyxSessionLayer layer) {
    try {
      return buildPluginContent(context, layer.build(), widget.markdown);
    } on Object {
      return const Text('插件内容加载失败');
    }
  }
}
