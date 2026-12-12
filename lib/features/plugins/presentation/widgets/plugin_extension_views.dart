// 在聊天界面展示插件扩展点内容：消息渲染器替换正文，会话层提供浮动入口、全屏层，并按插件请求每会话自动展开一次。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/extensions/nyx_plugin_extensions.dart';
import '../../domain/services/nyx_plugin_sdk.dart';
import 'plugin_sandbox_html.dart';
import 'plugin_script_sandbox.dart';
import 'plugin_session_routes.dart';
import 'plugin_slot_host.dart';

/// 由聊天页提供的 Markdown 正文渲染器；HTML 使用独立的只读沙箱展示。
typedef PluginMarkdownBuilder = Widget Function(
  BuildContext context,
  String text,
);

Widget buildPluginContent(
  BuildContext context,
  NyxRenderedContent content,
  PluginMarkdownBuilder markdown, {
  String? pluginId,
  String? cardId,
  String? protocol,
  NyxPluginRuntimeRegistry? registry,
  bool Function()? isCurrent,
}) => switch (content) {
  NyxMarkdownContent(markdown: final text) => markdown(context, text),
  NyxHtmlContent(:final html) => PluginSandboxHtml(html: html),
  NyxScriptSandboxContent(:final document) => _buildScriptSandbox(
    context,
    document,
    pluginId: pluginId,
    cardId: cardId,
    protocol: protocol,
    registry: registry,
    isCurrent: isCurrent,
  ),
  NyxWidgetContent(:final build) => switch (build(context)) {
    final Widget widget => widget,
    _ => const SizedBox.shrink(),
  },
};

Widget _buildScriptSandbox(
  BuildContext context,
  NyxScriptSandboxDocument document, {
  String? pluginId,
  String? cardId,
  String? protocol,
  NyxPluginRuntimeRegistry? registry,
  bool Function()? isCurrent,
}) {
  final scope = PluginSlotScope.maybeOf(context);
  final owner = registry ?? scope?.registry;
  final binding = scope?.readSandboxCard?.call();
  final card = cardId ?? binding?.cardId;
  final trustedProtocol = protocol ?? binding?.protocol;
  if (document.useConversationDocuments ||
      owner == null ||
      pluginId == null ||
      card == null ||
      isCurrent == null ||
      trustedProtocol != document.protocol) {
    return const SizedBox.shrink();
  }
  return PluginScriptSandbox(
    registry: owner,
    pluginId: pluginId,
    cardId: card,
    protocol: trustedProtocol!,
    document: document,
    isCurrent: isCurrent,
  );
}

/// 按优先级询问消息渲染器，首个返回内容的渲染器替换正文；无渲染器时走 [fallback]。
class PluginMessageBody extends StatefulWidget {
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
  State<PluginMessageBody> createState() => _PluginMessageBodyState();
}

class _PluginMessageBodyState extends State<PluginMessageBody> {
  NyxPluginRuntimeRegistry? _registry;
  StreamSubscription<int>? _changes;
  NyxRenderedContent? _content;
  NyxRegisteredExtension<NyxMessageRenderer>? _contentOwner;
  int _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final registry = PluginSlotScope.maybeOf(context)?.registry;
    if (identical(registry, _registry)) return;
    final previous = _changes;
    if (previous != null) unawaited(previous.cancel());
    _registry = registry;
    _changes = registry?.changes.listen((_) => _refresh(notify: true));
    _refresh();
  }

  @override
  void didUpdateWidget(covariant PluginMessageBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.message, after = widget.message;
    if (before.messageId != after.messageId ||
        before.role != after.role ||
        before.text != after.text ||
        before.isStreaming != after.isStreaming) {
      _refresh();
    }
  }

  void _refresh({bool notify = false}) {
    final generation = ++_generation;
    final registry = _registry;
    if (registry == null) {
      _content = null;
      _contentOwner = null;
      if (notify && mounted) setState(() {});
      return;
    }
    final result = _render(
      registry,
      registry.messageRenderers,
      0,
      generation,
      widget.message,
    );
    if (result is Future<NyxRenderedContent?>) {
      // 保留上一帧内容直至异步渲染返回，避免 registry 刷新时消息闪烁空白。
      unawaited(
        result.then(
          (content) {
            if (!mounted || generation != _generation) return;
            setState(() {
              _content = content;
              if (content == null) _contentOwner = null;
            });
          },
          onError: (Object _, StackTrace _) {
            if (!mounted || generation != _generation) return;
            setState(() {
              _content = null;
              _contentOwner = null;
            });
          },
        ),
      );
    } else {
      _content = result;
      if (result == null) _contentOwner = null;
      if (notify && mounted) setState(() {});
    }
  }

  FutureOr<NyxRenderedContent?> _render(
    NyxPluginRuntimeRegistry registry,
    List<NyxRegisteredExtension<NyxMessageRenderer>> renderers,
    int index,
    int generation,
    NyxMessageRenderContext message,
  ) {
    if (!mounted || generation != _generation || index >= renderers.length) {
      return null;
    }
    final item = renderers[index];
    bool registered() => registry.messageRenderers.any(
      (current) => identical(current.value, item.value),
    );
    try {
      if (!registered()) {
        return _render(registry, renderers, index + 1, generation, message);
      }
      final result = item.value.render(message);
      if (result is Future<NyxRenderedContent?>) {
        return result.then(
          (content) {
            if (!mounted || generation != _generation || !registered()) {
              return null;
            }
            if (content != null) {
              _contentOwner = item;
              return content;
            }
            return _render(registry, renderers, index + 1, generation, message);
          },
          onError: (Object _, StackTrace _) =>
              _render(registry, renderers, index + 1, generation, message),
        );
      }
      if (registered() && result != null) {
        _contentOwner = item;
        return result;
      }
      return _render(registry, renderers, index + 1, generation, message);
    } on Object {
      return _render(registry, renderers, index + 1, generation, message);
    }
  }

  @override
  void dispose() {
    _generation++;
    final changes = _changes;
    if (changes != null) unawaited(changes.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = _content;
    final owner = _contentOwner;
    final generation = _generation;
    final registry = _registry;
    final scope = PluginSlotScope.maybeOf(context);
    final card = scope?.readSandboxCard?.call();
    bool current() =>
        mounted &&
        generation == _generation &&
        owner != null &&
        registry != null &&
        identical(_registry, registry) &&
        registry.messageRenderers.any(
          (item) =>
              item.pluginId == owner.pluginId &&
              identical(item.value, owner.value),
        ) &&
        scope?.readSandboxCard?.call() == card;
    return content == null
        ? widget.fallback(context)
        : buildPluginContent(
            context,
            content,
            widget.markdown,
            pluginId: owner?.pluginId,
            isCurrent: current,
          );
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
        final open = layers.where((item) => _key(item) == _open).firstOrNull;
        return Column(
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
    final registry = scope?.registry;
    Widget page(BuildContext route) => Scaffold(
      appBar: AppBar(title: Text(layer.label)),
      body: SafeArea(
        child: registry == null
            ? _content(route, layer)
            : PluginSlotScope(
                registry: registry,
                readSandboxCard: scope?.readSandboxCard,
                onSuggestionSelected: scope?.onSuggestionSelected,
                child: Builder(builder: (inner) => _content(inner, layer)),
              ),
      ),
    );
    Navigator.of(context).push(
      registry == null
          ? MaterialPageRoute<void>(fullscreenDialog: true, builder: page)
          : PluginSessionRoutes.forRegistry(registry)
                .fullscreen(source: ModalRoute.of(context), builder: page),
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

  Widget _content(BuildContext context, NyxSessionLayer layer) =>
      _PluginLayerContent(layer: layer, markdown: widget.markdown);
}

/// 同步原生层立即展示，脚本层等待回调；切换或撤销后丢弃旧回调。
class _PluginLayerContent extends StatefulWidget {
  const _PluginLayerContent({required this.layer, required this.markdown});

  final NyxSessionLayer layer;
  final PluginMarkdownBuilder markdown;

  @override
  State<_PluginLayerContent> createState() => _PluginLayerContentState();
}

class _PluginLayerContentState extends State<_PluginLayerContent> {
  NyxPluginRuntimeRegistry? _registry;
  StreamSubscription<int>? _changes;
  NyxRenderedContent? _content;
  bool _failed = false;
  int _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final registry = PluginSlotScope.maybeOf(context)?.registry;
    if (identical(_registry, registry) && _generation != 0) return;
    final old = _changes;
    if (old != null) unawaited(old.cancel());
    _registry = registry;
    _changes = registry?.changes.listen((_) => _refresh(notify: true));
    _refresh();
  }

  @override
  void didUpdateWidget(covariant _PluginLayerContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.layer, widget.layer)) _refresh();
  }

  bool _registered(NyxSessionLayer layer) =>
      _registry == null ||
      _registry!.sessionLayers.any((entry) => identical(entry.value, layer));

  void _refresh({bool notify = false}) {
    final generation = ++_generation;
    final layer = widget.layer;
    _failed = false;
    try {
      if (!_registered(layer)) {
        _content = null;
        if (notify && mounted) setState(() {});
        return;
      }
      final result = layer.build();
      if (result is Future<NyxRenderedContent>) {
        // 保留旧内容直至新渲染完成，避免会话层刷新时闪烁空白。
        unawaited(
          result.then(
            (content) {
              if (!mounted ||
                  generation != _generation ||
                  !_registered(layer)) {
                return;
              }
              setState(() => _content = content);
            },
            onError: (Object _, StackTrace _) {
              if (!mounted || generation != _generation) return;
              setState(() {
                _content = null;
                _failed = true;
              });
            },
          ),
        );
      } else {
        _content = result;
        if (notify && mounted) setState(() {});
      }
    } on Object {
      _content = null;
      _failed = true;
      if (notify && mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    _generation++;
    final changes = _changes;
    if (changes != null) unawaited(changes.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = _content;
    if (content != null) {
      final registry = _registry;
      final layer = widget.layer;
      final owner = registry?.sessionLayers
          .where((item) => identical(item.value, layer))
          .firstOrNull;
      final generation = _generation;
      final scope = PluginSlotScope.maybeOf(context);
      final card = scope?.readSandboxCard?.call();
      bool current() =>
          mounted &&
          generation == _generation &&
          identical(widget.layer, layer) &&
          _registered(layer) &&
          scope?.readSandboxCard?.call() == card;
      return buildPluginContent(
        context,
        content,
        widget.markdown,
        pluginId: owner?.pluginId,
        isCurrent: current,
      );
    }
    return _failed
        ? Text(NyxStrings.tr(context, '插件内容加载失败', 'Failed to load plugin content'))
        : const SizedBox.shrink();
  }
}
