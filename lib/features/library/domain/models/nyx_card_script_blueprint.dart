// 定义原生角色卡的 ESM 入口、执行域文件、ABI v2 权限和可选 UI 槽位配置，不持有运行时能力。
enum NyxCardScriptUiMode {
  panel('panel'),
  headless('headless');

  const NyxCardScriptUiMode(this.id);
  final String id;

  static NyxCardScriptUiMode? tryParse(Object? raw) => switch (raw) {
    'panel' => panel,
    'headless' => headless,
    _ => null,
  };
}

/// 控制原生卡脚本是无头后台运行还是附带可折叠面板；不影响脚本会话生命周期。
final class NyxCardScriptUiConfig {
  const NyxCardScriptUiConfig({
    this.mode = NyxCardScriptUiMode.panel,
    this.height = defaultHeight,
    this.collapsible = true,
    this.initiallyExpanded = true,
  });

  static const double minHeight = 64;
  static const double maxHeight = 720;
  static const double defaultHeight = 320;

  final NyxCardScriptUiMode mode;
  final double height;
  final bool collapsible;
  final bool initiallyExpanded;

  bool get isDefault =>
      mode == NyxCardScriptUiMode.panel &&
      height == defaultHeight &&
      collapsible &&
      initiallyExpanded;

  Map<String, Object?> toJson() => {
    'mode': mode.id,
    if (mode == NyxCardScriptUiMode.panel) ...{
      'height': height,
      'collapsible': collapsible,
      'initiallyExpanded': initiallyExpanded,
    },
  };
}

final class NyxCardScriptBlueprint {
  NyxCardScriptBlueprint({
    required this.entry,
    Iterable<String> css = const [],
    required Iterable<String> files,
    Iterable<String> permissions = const [],
    this.ui = const NyxCardScriptUiConfig(),
    Map<String, Object?>? contributions,
  }) : css = List.unmodifiable(css),
       files = List.unmodifiable(files),
       permissions = List.unmodifiable(permissions),
       contributions = contributions == null ? null : _freezeMap(contributions);

  final String entry;
  final List<String> css;
  final List<String> files;

  /// 复用插件 ABI v2 能力 ID；逐会话授权后透传给会话宿主做权限拦截。
  final List<String> permissions;
  final NyxCardScriptUiConfig ui;
  final Map<String, Object?>? contributions;

  Map<String, Object?> toJson() => {
    'entry': entry,
    'css': css,
    'files': files,
    if (permissions.isNotEmpty) 'permissions': permissions,
    if (!ui.isDefault) 'ui': ui.toJson(),
    if (contributions != null) 'contributions': contributions,
  };

  static Map<String, Object?> _freezeMap(Map<String, Object?> value) =>
      Map.unmodifiable({
        for (final entry in value.entries) entry.key: _freeze(entry.value),
      });

  static Object? _freeze(Object? value) => switch (value) {
    Map<String, Object?> map => _freezeMap(map),
    List<Object?> list => List<Object?>.unmodifiable(list.map(_freeze)),
    null || String() || bool() || int() => value,
    double number when number.isFinite => number,
    _ => throw const FormatException('原生脚本贡献必须是 JSON 数据'),
  };
}
