// 定义原生角色卡的 ESM 入口、执行域文件和不可变贡献声明，不持有运行时能力。
final class NyxCardScriptBlueprint {
  NyxCardScriptBlueprint({
    required this.entry,
    Iterable<String> css = const [],
    required Iterable<String> files,
    Map<String, Object?>? contributions,
  }) : css = List.unmodifiable(css),
       files = List.unmodifiable(files),
       contributions = contributions == null ? null : _freezeMap(contributions);

  final String entry;
  final List<String> css;
  final List<String> files;
  final Map<String, Object?>? contributions;

  Map<String, Object?> toJson() => {
    'entry': entry,
    'css': css,
    'files': files,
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
