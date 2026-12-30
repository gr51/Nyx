// 跟踪当前会话自行打开的插件全屏路由，使展示层共享原文档租约而不放行无关导航。
import 'package:material_ui/material_ui.dart';

import '../../domain/services/nyx_plugin_sdk.dart';

/// 只以会话注册表为弱键；不将页面或会话保存在全局强引用中。
final class PluginSessionRoutes extends ChangeNotifier {
  PluginSessionRoutes._();

  static final _sessions = Expando<PluginSessionRoutes>();

  static PluginSessionRoutes forRegistry(NyxPluginRuntimeRegistry registry) =>
      _sessions[registry] ??= PluginSessionRoutes._();

  final _routes = <ModalRoute<dynamic>, ModalRoute<dynamic>?>{};
  bool _scheduled = false;

  bool isCurrent(ModalRoute<dynamic>? source) {
    if (source == null || source.isCurrent) return true;
    for (final entry in _routes.entries) {
      if (!entry.key.isCurrent) continue;
      var ancestor = entry.value;
      final visited = <ModalRoute<dynamic>>{};
      while (ancestor != null && visited.add(ancestor)) {
        if (identical(ancestor, source)) return true;
        ancestor = _routes[ancestor];
      }
    }
    return false;
  }

  /// 子路由沿用最初的聊天路由，且仅在该插件路由位于栈顶时保留租约。
  Route<void> fullscreen({
    required ModalRoute<dynamic>? source,
    required WidgetBuilder builder,
  }) {
    final root = source;
    final route = _PluginSessionRoute(routes: this, builder: builder);
    _routes[route] = root;
    return route;
  }

  void _changed() {
    if (_scheduled) return;
    _scheduled = true;
    // Navigator 会在构建/布局中变更 route 状态；宿主的重建推迟到帧末。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      notifyListeners();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
}

final class _PluginSessionRoute extends MaterialPageRoute<void> {
  _PluginSessionRoute({required this.routes, required super.builder})
    : super(fullscreenDialog: true);

  final PluginSessionRoutes routes;

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    super.didChangeNext(nextRoute);
    routes._changed();
  }

  @override
  void didPopNext(Route<dynamic> nextRoute) {
    super.didPopNext(nextRoute);
    routes._changed();
  }

  @override
  void dispose() {
    routes._routes.remove(this);
    routes._changed();
    super.dispose();
  }
}
